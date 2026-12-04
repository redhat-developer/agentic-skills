# Security Policy

## Reporting a Vulnerability

Security issues in this project are handled through **Red Hat Product Security**,
the same process used for Red Hat products.

- Email **secalert@redhat.com**, or
- follow the instructions at <https://access.redhat.com/security/team/contact/>,
  which include Red Hat Product Security's PGP key for encrypted reports.

**Do not open a public GitHub issue for security vulnerabilities.** Name this
repository (`redhat-developer/agentic-skills`) and the affected skill in your report,
and include:

- Description of the vulnerability
- Steps to reproduce
- Potential impact
- Suggested fix (if any)

Red Hat Product Security coordinates acknowledgement, fixes and disclosure under
[Red Hat Coordinated Vulnerability Disclosure](https://access.redhat.com/articles/red-hat-coordinated-vulnerability-disclosure).

## Scope

This project contains AI agent skill definitions, reference documentation,
and shell scripts. The test fixtures intentionally contain fake credentials
(e.g., `supersecretpassword123`, dummy bearer tokens) as audit targets —
these are not real secrets.

Security concerns most relevant to this project:

- Shell scripts in `skills/*/scripts/` that run on user machines
- Skill instructions that could cause agents to take unintended actions
- Reference documentation that recommends insecure configurations
