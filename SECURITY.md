# Security policy

## Reporting a vulnerability

Please do not open a public issue for a security problem. Use the private vulnerability reporting feature of the hosting
platform (on GitHub: the repository's **Security** tab, then **Report a vulnerability**), and include:

- the affected version or commit,
- steps to reproduce, and the impact you observed,
- any proof-of-concept you are willing to share.

You should get an acknowledgement within a few working days. Please allow time for a fix before disclosing the issue publicly.

## Scope and known limitations

AgentOS Desktop runs a local API gateway (`http://localhost:8888/agentos`) and starts local inference and tool servers. Reports are
especially welcome for: authentication and authorization of the gateway and its Kits, file access outside the intended directories,
command execution through tool servers or the Harness, and the handling of tokens and secrets.

Known limitation: AppKit lets a registering app declare its own `bundleId`, so the per-app scoping of HarnessKit does not stop a
malicious local app from impersonating another app (see the README).

Secrets must never be committed. If you find a credential in this repository or its history, report it privately as described above.
