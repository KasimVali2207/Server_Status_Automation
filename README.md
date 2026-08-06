# IBM WAS ND — Application Status Check Automation

Automates the manual process of checking whether an IBM WebSphere Application Server (WAS ND) application is **running or stopped** — without logging into the WAS Admin Console.

## What It Does

Replaces this manual workflow:
1. Get server details
2. SSH into the WAS server
3. Open WAS Admin Console in browser
4. Navigate: Servers → WebSphere Application Servers
5. Find the application in the cluster and read status

With **one command** that returns `YES` (running) or `NO` (stopped).

## Files

| File | Description |
|---|---|
| `was_check.sh` | Shell script — Linux / Mac / Git Bash |
| `was_check.ps1` | PowerShell script — Windows |
| `was_check.yml` | Ansible playbook — single or multiple servers |
| `inventory.ini` | Ansible inventory — add your WAS server IPs here |
| `ansible.cfg` | Ansible configuration |

## Usage

### Shell (Linux/Mac/Git Bash)
```bash
chmod +x was_check.sh

# Check if one app is running
./was_check.sh -h 192.168.1.10 -u wasadmin -a MyWebApp

# List ALL apps and their status
./was_check.sh -h 192.168.1.10 -u wasadmin --list-apps
```

### PowerShell (Windows)
```powershell
# Check if one app is running
.\was_check.ps1 -WasHost 192.168.1.10 -User wasadmin -App MyWebApp

# List ALL apps and their status
.\was_check.ps1 -WasHost 192.168.1.10 -User wasadmin -ListApps
```

### Ansible
```bash
# Check one app (quick, no inventory file needed)
ansible-playbook was_check.yml -i "192.168.1.10," -u wasadmin -e "app_name=MyWebApp"

# List all apps
ansible-playbook was_check.yml -i "192.168.1.10," -u wasadmin -e "list_apps=true"

# Run across all servers in inventory
ansible-playbook was_check.yml -i inventory.ini -e "app_name=MyWebApp"
```

## How It Works

The scripts SSH into the WAS server and run `wsadmin.sh` (IBM's admin CLI), which queries the **Application MBean** directly — the same data source the WAS Admin Console uses.

```
Your Machine → SSH → WAS Server → wsadmin → Application MBean → YES / NO
```

## Optional Parameters

| Flag | Shell | PowerShell | Default |
|---|---|---|---|
| WAS profile | `-p AppSrv01` | `-Profile AppSrv01` | `AppSrv01` |
| WAS home path | `-W /opt/IBM/...` | `-WasHome /opt/IBM/...` | `/opt/IBM/WebSphere/AppServer` |
| SOAP port | `-q 8880` | `-SoapPort 8880` | `8880` |
| SSH key | `-k ~/.ssh/id_rsa` | `-SshKey ~/.ssh/id_rsa` | `~/.ssh/id_rsa` |
| SSH port | `-P 22` | `-SshPort 22` | `22` |

## Requirements

- SSH key-based authentication to the WAS server
- `wsadmin.sh` accessible on the remote WAS server
- WAS SOAP connector running (port `8880` by default)
