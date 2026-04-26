Background from https://notebooklm.google.com/notebook/bb0eef7a-17e2-4787-99b4-86659b154aae?authuser=1.

Implementing secure dev containers for AI coding agents is essential because modern agents possess a "lethal trifecta": high-reasoning LLM capabilities, permission to execute arbitrary code, and exposure to untrusted third-party content. If an agent hallucinates or is targeted by a prompt injection attack, it could delete repositories, alter configurations, or exfiltrate sensitive credentials. 

To build a secure, zero-trust architecture for AI agents like Claude Code, Gemini CLI, or Codex, you should implement the following best practices:

### 1. Kernel-Level Isolation and Privilege Reduction
The foundation of a secure dev container is minimizing the container's interaction with the host kernel to prevent privilege escalation or container escapes.
*   **Drop unnecessary capabilities:** By default, drop all Linux kernel capabilities (`cap_drop: [ALL]`). Only add back exactly what is required for operation, such as `NET_ADMIN` and `NET_RAW` if you are using an internal firewall.
*   **Prevent privilege escalation:** Apply the `security_opt: [no-new-privileges:true]` flag. This prevents the agent from exploiting setuid or setgid binaries to gain elevated access within the container.
*   **Remove or restrict `sudo`:** Run the container without the `sudo` binary. If `sudo` is required to initialize a firewall script, limit its access to that single command and immediately remove the user from the `sudo` group afterward.

### 2. Filesystem Scoping and Non-Root Execution
Your dev container should limit exactly what an AI agent can read, modify, or destroy.
*   **Use non-root users:** Always run the agent as a dedicated non-root user (e.g., creating a user with UID 1001).
*   **Scope workspace mounts:** Limit the agent's filesystem view strictly to the specific project directory (usually mounted at `/workspace`). Never mount the entire user home directory into the container, as this grants the agent access to every SSH key and global configuration file on your host. 
*   **Block destructive remote actions:** Do not mount SSH keys or Git credentials if you want to prevent the agent from accidentally (or maliciously) force-pushing code to a remote repository. If credentials must be mounted, make them read-only.

### 3. Implement Strict Network Firewalls
Containers have full outbound network access by default, which allows rogue agents to exfiltrate data or download malicious packages. 
*   **Default-deny egress:** Configure an `iptables`-based firewall script that runs at container startup, blocking all outbound traffic by default. 
*   **Maintain strict allowlists:** Only permit outbound connections to explicitly trusted domains, such as the agent's API (e.g., `api.anthropic.com`, `generativelanguage.googleapis.com`), GitHub, and verified package registries (e.g., npm).
*   **Disable IPv6:** Ensure IPv6 is disabled at container creation or restrict it using `ip6tables` to prevent attackers from bypassing your firewall via the IPv6 stack.

### 4. Mitigate VS Code IPC Socket Escapes
If you are using VS Code's Dev Containers extension, the architecture inherently creates Unix sockets (e.g., `/tmp/vscode-ipc-*.sock`) and environment variables that bridge the host and container. An agent can abuse these to execute arbitrary commands directly on your host machine. You must apply a multi-layered defense to block this:
*   **Clear remote environments:** Use the `remoteEnv` property in your `devcontainer.json` to nullify dangerous variables like `VSCODE_IPC_HOOK_CLI`.
*   **Harden the shell:** Because agents often invoke non-interactive login shells, inject a hardening script at the very top of `.bashrc` that unsets IPC variables before the shell fully loads.
*   **Run a background socket cleanup:** Set up a background process (e.g., via your Docker Compose command) that continuously scans for and deletes VS Code IPC and Git sockets in the `/tmp` directory.

### 5. Just-In-Time Secret Management
Exposing primary API keys inside a container creates a massive credential exfiltration risk. 
*   **Never store secrets on disk or in `.env` files:** Use indirect methods like mapping host environment variables (e.g., `${localEnv:VAR}`) into the dev container.
*   **Use Vault Injection:** Leverage tools like the 1Password CLI (`op`) to fetch secrets dynamically into memory when the container initializes. Render the token via a pre-create `initializeCommand` hook on the host, and use a `postStartCommand` to delete the temporary token file immediately after the container starts.
*   **Enforce least privilege for cloud identities:** If your agent requires cloud access (like Vertex AI or AWS), use a dedicated service account granting *only* the specific roles needed for model interaction, preventing the agent from tampering with production environments.

### 6. Dependency Isolation and Automated Validation
AI agents generate code rapidly, but they also hallucinate syntax or insecure packages. 
*   **Isolate agent dependencies:** Install the AI CLI tools globally inside the container (e.g., using `pipx`) while keeping the project's own dependencies in a separate virtual environment to avoid version conflicts.
*   **Establish a fast feedback loop:** Build automated validation loops into the container using tools like Ruff, ESLint, or Pytest. Integrating these static analysis tools helps the agent self-correct formatting, linting, and security flaws instantly without manual developer intervention.

### 7. Governance and Operational Guardrails
Finally, technical boundaries must be complemented by clear operational workflows.
*   **Enforce "Plan Mode":** Configure agents to default to "Plan Mode" for complex tasks. This forces the AI to output a detailed markdown plan of intended file changes, establishing an audit trail and allowing human-in-the-loop review before execution.
*   **Maintain standardized context files:** Use structured context documents like `CLAUDE.md` or `GEMINI.md` to feed the agent project-specific architectural patterns, test commands, and security constraints, ensuring the agent aligns with your team's security posture.
