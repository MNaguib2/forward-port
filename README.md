# etolv Port Forwarding Manager

A Flutter desktop app (Windows and Linux; no Electron) for reaching TCP services in a remote LAN over a VPN. It has two independent modes, and the interface is available in **English and Arabic** with full right-to-left layout.

| Mode | Runs on | Mechanism | Platforms |
|---|---|---|---|
| **Direct Port Forwarding** | PC A (VPN server side) | Windows: `netsh interface portproxy` plus a Windows Firewall rule. Linux: an nftables DNAT rule restricted to the allowed sources | Windows and Linux |
| **SSH Tunnel (Multi-Forwarding)** | PC B (VPN client) | One `ssh -N -L … -L …` process connecting to PC A | Windows and Linux |

```
Direct: PC B ──► 10.8.0.1:3000 (PC A portproxy) ──► 192.168.1.100:3000
SSH:    PC B localhost:3000 ══ ssh (one connection) ══► PC A ──► 192.168.1.100:3000
                 localhost:4000 ══════════╝                └──► 192.168.1.101:8080
```

---

## SSH Tunnel mode

### Requirements
- **PC B (this app):** an OpenSSH client. The app searches `PATH` for `ssh`/`ssh.exe`, then falls back to `C:\Windows\System32\OpenSSH` and `C:\Program Files\OpenSSH`. If it isn't found, the app shows installation instructions.
  - Windows: Settings → Optional features → *OpenSSH Client*, or `Add-WindowsCapability -Online -Name OpenSSH.Client~~~~0.0.1.0`
  - Linux: `sudo apt install openssh-client` / `sudo dnf install openssh-clients`
- **PC A:** a running SSH server that allows TCP forwarding (`AllowTcpForwarding yes`, which is the default). On Windows, install *OpenSSH Server*.
- **Password authentication and passphrase-protected keys** need OpenSSH **8.4 or newer** (for `SSH_ASKPASS_REQUIRE`) and secure storage (`flutter_secure_storage`): on Windows it works out of the box, on Linux it needs libsecret and a running keyring. **Keys without a passphrase work everywhere.** With older OpenSSH, passphrase-protected keys must be loaded into `ssh-agent`.
- **Several SSH servers:** each connection has a name, its own settings, forwards and ssh process, and they can run at the same time. A local port can be used by only one connection.
- **This PC view:** shows the local SSH client (version, tools, keys in `~/.ssh` with a *Use in* button) and the local SSH server (installed / running, port, public key and password login, TCP forwarding, authorized_keys). It can generate a key pair (Ed25519 or RSA 4096, optional passphrase), add it to this PC's authorized_keys, and export the private key. It can also generate strong passwords.
  - **Server control:** start / stop the SSH server, refresh its status, and turn password login and public key login on or off. Windows needs the app to run as administrator (*Restart as administrator* is offered); on Linux each action asks for the password through polkit (`pkexec`). Login changes go into a managed block at the top of `sshd_config` (first value wins, so it overrides `Include`d drop-ins), are validated with `sshd -t`, keep a backup in `sshd_config.etolv.bak`, and reload the server. Turning off both login methods is refused.
  - **Who can log in:** the account to log in as (Windows domain accounts as `DOMAIN\user`), `AllowUsers` / `AllowGroups` / `DenyUsers` / `DenyGroups` and `PermitRootLogin` from `sshd_config`, a warning when the current account is filtered out, and a ready-to-copy `ssh` command for each of this PC's IPv4 addresses.
- **Pasting a private key:** in a connection's authentication settings, *Paste…* next to *Browse…* accepts a private key's text. It is checked (public keys and PuTTY `.ppk` files are rejected with an explanation), saved into `~/.ssh` readable only by the user, and selected for the connection. An existing file is never overwritten.

### Sections
1. **SSH server connection:** host, port, user, authentication method (password or private key), timeout and auto-reconnect. **Test SSH Connection** checks:
   - that the server is reachable and answers with an SSH banner
   - the host key
   - authentication
2. **Port forwarding rules:** add, edit, remove and enable/disable rules. Each rule has a **local port** (unique), a **destination IP** inside Network A (`127.0.0.1` means PC A itself) and a **destination port**.
   - **Verify from PC A** runs `ssh -W dest:port`. PC A's `sshd` opens the TCP connection itself, so the result reflects **PC A's** network view, and no remote command or shell runs.
   - **Check local ports** finds programs already listening on PC B, using `netstat` + `tasklist` on Windows and `ss -ltnp` on Linux, plus an actual bind attempt.
3. **Active tunnels:**
   - Start All, Stop All, and Restart the SSH connection.
   - Session status with PID, uptime and reconnect countdown.
   - Each tunnel's local URL (copyable), destination and status.
   - The equivalent command and a filtered connection log.

### How the tunnel works
- **One ssh process carries every enabled rule.** Each rule becomes `-L 127.0.0.1:<local>:<dest>:<port>`. Binding to loopback only means the tunnels are never exposed to PC B's own LAN.
- **`ExitOnForwardFailure=yes`:** if any listener can't be opened, ssh exits and the app names the port.
- **Disconnections are detected** through `ServerAliveInterval`/`CountMax` and process exit. With auto-reconnect on, transient failures retry with backoff. Permanent failures stop and are reported: authentication, host key, forward setup, or forwarding prohibited.
- **Stopping, starting or editing a single tunnel restarts the ssh process** with the new set of forwards. ssh cannot drop one `-L` from a running connection, and the UI says so before it happens.
- **On app exit** the ssh process is terminated.

### Security
- **Host keys:**
  - `StrictHostKeyChecking=yes`, so unknown keys are **never** accepted automatically.
  - *Review host key* shows SHA256 fingerprints (from `ssh-keyscan` + `ssh-keygen -l`) and the command to print PC A's own fingerprint. Only the keys the user ticks are written to `~/.ssh/known_hosts`.
  - A **changed** host key blocks the connection and shows a man-in-the-middle warning.
- **Passwords:**
  - Never stored in plain text, never placed in arguments or environment variables, and never logged.
  - Passwords and key passphrases are stored with `flutter_secure_storage` (Windows: AES-GCM encrypted, key in Credential Manager; Linux: keyring via libsecret).
  - ssh fetches the secret through a small askpass helper. For each ssh launch the app listens on `127.0.0.1` and issues a random 256-bit, single-use token that expires after 5 minutes. The helper sends the token and receives the secret once. The token, not the secret, is in ssh's environment. The helper ignores the prompt text, which can come from the server.
  - The JSON config contains no secrets.
- **Safe process execution:** every process is started with `Process.start(runInShell: false)` and separate arguments. IPs, ports, usernames (which may not start with `-`) and paths are validated before use. Destination checks use `-W`, not remote commands.

---

## Direct Port Forwarding mode (Windows and Linux)

1. **Destination:** a real TCP connect checks whether the port is open, closed or timing out. Device reachability uses ICMP plus common TCP ports.
2. **Listen address and availability:** choose the VPN interface and port, and who may connect (VPN subnet, a single client, or custom CIDRs). The checks cover:
   - administrator rights and the IP Helper service
   - that the listen IP is a local interface (warns on Public networks)
   - that the port is free (names the process if not)
   - existing portproxy rules: a conflicting rule blocks the change and is never silently overwritten
3. **Confirm:**
   - creates the portproxy and firewall rules (`localip` + `remoteip` restricted, never "any")
   - verifies them and confirms the listener accepts connections
   - rolls back on failure

The **Active rules** table offers check, stop and delete for each rule. Rules created outside the app are shown read-only. The app starts unelevated; *Restart as administrator* relaunches it through UAC.

### On Linux (nftables)

The same three stages run on Linux; only the mechanism differs.

| | Windows | Linux |
|---|---|---|
| Forwarding | `netsh interface portproxy` | DNAT in the app's own table `ip etolv_portforward` |
| Who may connect | Windows Firewall rule (`localip` + `remoteip`) | `ip saddr { … }` inside the same DNAT rule. Other sources are never forwarded |
| Service | IP Helper (`iphlpsvc`) | kernel IPv4 forwarding (`net.ipv4.ip_forward=1`) |
| Privileges | *Restart as administrator* (UAC) | runs as root directly, otherwise **pkexec** asks for the password once per action (create, start, stop, delete) |
| After reboot | rules persist | rules are cleared. Saved rules show **Missing** and come back with *Re-apply forwarding* |

- **Requirements:** `nftables` (`sudo apt install nftables` / `sudo dnf install nftables`) and `iproute2`. Without root you also need polkit (`pkexec`), which most desktops ship.
- **Rule layout:** each rule owns three base chains named after its listen endpoint, for example `pre_10_8_0_1_3000`:
  - `pre_…` (prerouting): scoped DNAT
  - `out_…` (output): the same DNAT for connections from PC A itself, which the app uses to verify the listener
  - `post_…` (postrouting): masquerade, so the destination replies through PC A, as it does with portproxy
- **Atomic changes:** scripts are applied with `nft -f -` (stdin), so a batch is committed completely or not at all. Creation uses `create chain`, which fails if the endpoint is already taken, so an existing rule is never overwritten. Removal is idempotent.
- **Reading rules needs root.** As root, the table is listed and compared exactly, including the scope. Without root the app never asks for a password just to refresh:
  - right after creation, it verifies what `nft --echo` confirmed
  - after that, status comes from live checks. The listener only answers through the output-chain DNAT, so a working listener proves the rule is there.
- **Other firewalls:** ufw, firewalld or Docker can drop forwarded traffic in their own tables. The app detects them and shows the exact allow rule to add, for example `sudo ufw route allow from 10.8.0.0/24 to 192.168.1.100 port 3000 proto tcp`.
- **Inspect or remove everything by hand:** `sudo nft list table ip etolv_portforward` and `sudo nft delete table ip etolv_portforward`.

---

## Languages

- **English and Arabic,** switchable from the header (🌐). The choice is saved, and the system language is used by default.
- **Arabic uses a full RTL layout.** IPs, ports, URLs and commands are kept left-to-right.
- **Every string lives in `lib/l10n/strings.dart`,** both languages side by side and compile-checked.
- **Results re-translate when you switch language,** including results already on screen: status messages are stored as functions of the strings class, not as fixed text.

## Storage

| Data | Windows | Linux |
|---|---|---|
| Direct rules | `%APPDATA%\Etolv\PortForwarding\rules.json` | `~/.config/etolv_port_forwarding/rules.json` (the live rules are in nftables) |
| SSH connections (profiles) + rules | `…\ssh_tunnels.json` (version 2; version 1 is migrated) | `…/ssh_tunnels.json` |
| Mode + language | `…\settings.json` | `…/settings.json` |
| SSH passwords + key passphrases | `flutter_secure_storage` (encrypted; key in Credential Manager) | `flutter_secure_storage` (keyring via libsecret) |

## Architecture

```
lib/
  app/        theme.dart (etolv brand + StatusColors), app_controller.dart (mode, language)
  core/       process_runner.dart (safe exec), validators.dart, app_paths.dart
  l10n/       strings.dart (English + Arabic)
  features/port_forwarding/
    models/       forwarding_rule, ssh_connection_config, tunnel_status, check_result, network_interface_info
    services/
      destination_checker.dart        TCP probe, banner, device reachability          (shared)
      local_port_inspector.dart       netstat/tasklist (Windows), ss (Linux), bind      (shared)
      network_interface_service.dart  VPN/LAN interface detection                       (Direct)
      port_forwarding_service.dart    netsh portproxy + IP Helper / nftables + ip_forward (Direct)
      nftables.dart                   nft script builder + parser (pure)                (Direct, Linux)
      linux_privilege.dart            root check, pkexec, tool paths                    (Direct, Linux)
      firewall_service.dart           netsh advfirewall                                 (Direct, Windows)
      privilege_service.dart          admin/root check, UAC relaunch, privilege mode    (Direct)
      forwarding_availability_checker.dart                                              (Direct)
      ssh_client_locator.dart         find ssh/ssh-keyscan/ssh-keygen, version          (SSH)
      ssh_command_builder.dart        all ssh argument lists (pure)                     (SSH)
      ssh_output_parser.dart          ssh stderr → events/failures                      (SSH)
      ssh_process.dart                process launcher abstraction                      (SSH)
      ssh_connection_service.dart     test, -W destination check, host keys             (SSH)
      credential_store.dart           flutter_secure_storage + askpass helper scripts   (SSH)
      askpass_broker.dart             loopback one-time-token secret hand-off to ssh    (SSH)
      ssh_key_inspector.dart          is a private key passphrase-protected?            (SSH)
      local_ssh_server.dart           this PC's sshd: service, sshd_config, keys file   (SSH, This PC)
      ssh_key_tools.dart              key pairs, strong passwords, authorized_keys      (SSH, This PC)
    data/         port_forwarding_repository, ssh_config_repository, app_settings_repository
    controller/   port_forwarding_controller (Direct), ssh_tunnel_controller (one SSH connection),
                  ssh_profiles_controller (all connections), this_pc_ssh_controller (This PC view)
    ui/           forwarding_mode_page (shell), port_forwarding_page/form, ssh_tunnel_page, widgets/
```

## Development

```bash
flutter test             # 113 tests: unit, controllers (simulated Windows/Linux + scripted ssh), widgets, real ssh/ss/nft on Linux
flutter run -d windows   # or -d linux
flutter build windows    # or linux
```

Build requirements for the desktop plugins (tray, window, secure storage, file dialogs):
- **Windows:** Visual Studio Build Tools with the *C++ ATL* component (needed by `flutter_secure_storage`).
- **Linux:** `sudo apt install libgtk-3-dev libsecret-1-dev libayatana-appindicator3-dev`. At runtime: `libsecret-1-0`, a keyring (GNOME Keyring / KWallet) and AppIndicator support.

- `test/fakes/fake_windows.dart` simulates netsh, the firewall, whoami and netstat.
- `test/fakes/fake_linux.dart` simulates id, pkexec, nft, sysctl, ip and ss.
- `test/services/linux_direct_test.dart` also applies the generated scripts with the real `nft` inside an unprivileged user and network namespace (`unshare -rn`). The host firewall is never touched.
- `test/fakes/fake_ssh.dart` scripts ssh processes: authentication, forward listeners, channel results and disconnects.
- `test/integration/real_ssh_test.dart` drives the real `ssh` binary against a closed port.
