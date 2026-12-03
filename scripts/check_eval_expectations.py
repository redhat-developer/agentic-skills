#!/usr/bin/env python3
"""Validate field paths asserted in eval expectations against committed CRD schemas.

Three expectations were found grading FOR output the API server rejects or silently
prunes. Nothing checked the expectations themselves. This does.

Only flags paths rooted at `spec.` that resolve in NO available schema — conservative by
design, because expectations are prose and a false positive is worse than a miss here.

Schemas are per product (skills/<product>/_schemas/). A product with no schemas has its
paths reported as unvalidated rather than failed, so a Tekton or Istio expectation is not
rejected for failing to appear in Argo's CRDs.
"""
import json
import pathlib
import re
import sys

# Skills live at skills/<product>/<skill>/. Schemas are PER PRODUCT: a Tekton
# expectation asserting spec.taskRef.name must not be validated against Argo CRDs and
# fail for a reason that has nothing to do with the expectation being wrong.
SKILL_GLOB = "skills/*/*/evals/evals.json"


def schema_dir_for(product):
    """Schemas a product's expectations are checked against.

    Convention: skills/<product>/_schemas/, with the Argo set kept where it already
    lives so the repo-audit skill can ship it as an asset.
    """
    shared = pathlib.Path("skills") / product / "_schemas"
    if shared.is_dir():
        return shared
    legacy = pathlib.Path("skills") / product / "argo-repo-audit" / "assets" / "schemas"
    return legacy if legacy.is_dir() else None

# Paths that are legitimately not in a CRD schema: other projects' CRDs we don't ship
# schemas for, or non-Argo kinds.
IGNORE_PREFIXES = (
    "spec.template.spec.",   # pod spec — core/v1, not in the Argo schemas
    "spec.strategy.canary.steps",  # list items, resolved positionally
)

# Known divergences between the schema we ship and what Red Hat's OpenShift GitOps
# actually serves. We fetch the ArgoCD CR schema from upstream argoproj-labs/argocd-operator
# because Red Hat's build has no public raw URL — but the two are NOT identical, and the
# product is the thing this repo targets. Each entry must cite how it was verified.
KNOWN_DIVERGENCES = {
    # Present on OpenShift GitOps 1.21.3, absent from argocd-operator v0.18.0.
    # Verified: `oc explain argocd.spec.controller.sharding.algorithm` resolves, and the
    # live CRD enum-validates legacy|round-robin|consistent-hashing.
    "spec.controller.sharding.algorithm":
        "OpenShift GitOps 1.21.3 has it; upstream argocd-operator v0.18.0 does not",

    # OpenShift GitOps 1.23+ / gitops-operator master: automatic Go runtime tuning.
    # Absent from the shipped upstream argocd-operator schema and from live 1.22.5
    # (`oc explain argocd.spec.controller.goRuntime` fails). Documented at
    # https://gitops-operator.readthedocs.io/en/latest/usage/go-runtime-tuning/
    "spec.controller.goRuntime":
        "OpenShift GitOps 1.23+ / operator master; absent from shipped argocd-operator schema and 1.22.5",
    "spec.controller.goRuntime.enabled":
        "OpenShift GitOps 1.23+ / operator master; absent from shipped argocd-operator schema and 1.22.5",
    "spec.controller.goRuntime.memoryLimitPercent":
        "OpenShift GitOps 1.23+ / operator master; absent from shipped argocd-operator schema and 1.22.5",

    # A CORE Kubernetes field, not an Argo CRD one, so it cannot resolve against the
    # Argo schemas this script loads. Verified against the Kubernetes batch/v1
    # OpenAPI spec: io.k8s.api.batch.v1.CronJobSpec.suspend, type boolean.
    # Cited by argo-cluster-debug eval 8 because a suspended CronJob is one of the
    # two things that make an Argo CD Application report health Suspended (the
    # other is a paused Rollout, whose spec.paused IS in the shipped schema).
    "spec.suspend":
        "core Kubernetes CronJob field (batch/v1), not an Argo CRD — no Argo schema covers it",
}


def load_schemas(schema_dir):
    out = {}
    if schema_dir is None or not schema_dir.is_dir():
        return out
    for f in sorted(schema_dir.glob("*.json")):
        try:
            out[f.stem] = json.loads(f.read_text())
        except Exception as exc:  # pragma: no cover
            print(f"  warn: could not parse {f.name}: {exc}", file=sys.stderr)
    return out


def resolve(schema, path):
    """True if dotted `path` resolves inside this schema's properties tree."""
    node = schema
    for part in path.split("."):
        props = node.get("properties")
        if not isinstance(props, dict):
            # arrays: step into items and retry this part
            items = node.get("items")
            if isinstance(items, dict):
                props = items.get("properties")
            if not isinstance(props, dict):
                return False
        if part not in props:
            return False
        node = props[part]
    return True


def main():
    path_re = re.compile(r"\bspec(?:\.[a-zA-Z][a-zA-Z0-9]*){1,6}\b")
    findings, diverged = [], []
    checked = 0

    eval_files = sorted(pathlib.Path(".").glob(SKILL_GLOB))

    # A check that examines nothing must FAIL, not report success. When skills moved
    # from skills/<skill>/ to skills/<product>/<skill>/ this script kept printing
    # "All asserted spec.* paths resolve" while globbing zero files. A guard that
    # passes by doing nothing is worse than no guard: it is actively reassuring.
    if not eval_files:
        print(f"FAIL: no eval files matched {SKILL_GLOB!r} — nothing was checked.",
              file=sys.stderr)
        print("Skills are expected at skills/<product>/<skill>/evals/evals.json.",
              file=sys.stderr)
        return 1

    products = sorted({pathlib.Path(f).parts[1] for f in eval_files})
    schemas_by_product = {p: load_schemas(schema_dir_for(p)) for p in products}
    for prod, sch in schemas_by_product.items():
        if not sch:
            print(f"  note: no CRD schemas for product '{prod}' — its spec.* paths are "
                  f"not validated. Add skills/{prod}/_schemas/ to enable checking.")

    for ef in eval_files:
        schemas = schemas_by_product.get(pathlib.Path(ef).parts[1], {})
        if not schemas:
            continue
        data = json.loads(ef.read_text())
        for ev in data.get("evals", []):
            blob = " ".join(ev.get("expectations", [])) + " " + str(ev.get("expected_output", ""))
            for raw in set(path_re.findall(blob)):
                if raw.startswith(IGNORE_PREFIXES):
                    continue
                # An expectation may name a wrong path precisely to forbid it.
                # Skip those: look for a negation within a short window either side.
                esc = re.escape(raw)
                negated = re.search(
                    r"(?:NOT|not|never|rather than|instead of|no longer)\W+(?:\w+\W+){0,3}" + esc
                    + r"|" + esc + r"\W+(?:\w+\W+){0,4}(?:is not|does not|was removed|is removed|no longer|deprecated|is silently)",
                    blob)
                if negated:
                    continue
                checked += 1
                if raw in KNOWN_DIVERGENCES:
                    diverged.append((raw, KNOWN_DIVERGENCES[raw]))
                    continue
                if not any(resolve(s, raw) for s in schemas.values()):
                    findings.append((str(ef), ev.get("id", "?"), raw))

    print(f"Products: {', '.join(products)}  ({len(eval_files)} eval file(s))")
    print(f"Checked {checked} distinct spec.* paths across eval expectations "
          f"against {sum(len(s) for s in schemas_by_product.values())} CRD schemas.\n")
    if diverged:
        print("Allowed via KNOWN_DIVERGENCES (shipped schema differs from the product):")
        for p_, why in sorted(set(diverged)):
            print(f"  {p_}\n      {why}")
        print()

    if not findings:
        print("All asserted spec.* paths resolve in at least one Argo CRD schema.")
        return 0

    print("Paths that resolve in NO available schema — verify each before trusting it:\n")
    for f, eid, p in sorted(findings):
        print(f"  \033[0;33m{p}\033[0m")
        print(f"      {f} (eval {eid})")
    print("\nA path may be legitimate if it belongs to a CRD whose schema isn't shipped")
    print("(Workflows, Events, GitOps Promoter). Confirm with `kubectl explain <kind>.<path>`")
    print("and either fix the expectation or add the schema to `make download-schemas`.")
    return 1


if __name__ == "__main__":
    sys.exit(main())
