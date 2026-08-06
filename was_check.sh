#!/bin/bash
###############################################################################
#  IBM WAS ND — Remote Application Status Check
#  Runs from YOUR machine → SSHes to the WAS server → asks wsadmin → YES / NO
#
#  Usage:
#    ./was_check.sh -h <WAS_SERVER_IP> -u <SSH_USER> -a <APP_NAME>
#
#  Examples:
#    ./was_check.sh -h 192.168.1.10 -u wasadmin -a MyWebApp
#    ./was_check.sh -h 192.168.1.10 -u wasadmin -a OrderService -p AppSrv01
#    ./was_check.sh -h 192.168.1.10 -u wasadmin --list-apps
#
#  Optional flags:
#    -p  <profile>    WAS profile name     (default: AppSrv01)
#    -s  <server>     WAS server name      (default: server1)
#    -W  <was_home>   WAS install path     (default: /opt/IBM/WebSphere/AppServer)
#    -q  <soap_port>  wsadmin SOAP port    (default: 8880)
#    -k  <key_file>   SSH private key file (default: ~/.ssh/id_rsa)
#    -P  <ssh_port>   SSH port             (default: 22)
#    --list-apps      List ALL apps and their status
###############################################################################

# ── Defaults ──────────────────────────────────────────────────────────────────
WAS_HOST=""
SSH_USER=""
APP_NAME=""
WAS_HOME="/opt/IBM/WebSphere/AppServer"
PROFILE="AppSrv01"
SERVER="server1"
SOAP_PORT=8880
SSH_KEY="$HOME/.ssh/id_rsa"
SSH_PORT=22
LIST_APPS=false

# ── Colors ────────────────────────────────────────────────────────────────────
RED='\033[0;31m'; GREEN='\033[0;32m'; YELLOW='\033[1;33m'
CYAN='\033[0;36m'; BOLD='\033[1m'; NC='\033[0m'

# ── Parse arguments ───────────────────────────────────────────────────────────
while [[ $# -gt 0 ]]; do
    case "$1" in
        -h)  WAS_HOST="$2";   shift 2 ;;
        -u)  SSH_USER="$2";   shift 2 ;;
        -a)  APP_NAME="$2";   shift 2 ;;
        -W)  WAS_HOME="$2";   shift 2 ;;
        -p)  PROFILE="$2";    shift 2 ;;
        -s)  SERVER="$2";     shift 2 ;;
        -q)  SOAP_PORT="$2";  shift 2 ;;
        -k)  SSH_KEY="$2";    shift 2 ;;
        -P)  SSH_PORT="$2";   shift 2 ;;
        --list-apps) LIST_APPS=true; shift ;;
        *)
            echo -e "${RED}Unknown option: $1${NC}"
            echo "Usage: $0 -h <host> -u <user> -a <AppName>"
            echo "       $0 -h <host> -u <user> --list-apps"
            exit 1 ;;
    esac
done

# ── Validate required args ────────────────────────────────────────────────────
if [[ -z "$WAS_HOST" || -z "$SSH_USER" ]]; then
    echo -e "${RED}ERROR: -h <WAS_SERVER_IP> and -u <SSH_USER> are required.${NC}"
    echo ""
    echo "Examples:"
    echo "  $0 -h 192.168.1.10 -u wasadmin -a MyWebApp"
    echo "  $0 -h 192.168.1.10 -u wasadmin --list-apps"
    exit 1
fi

if [[ "$LIST_APPS" = false && -z "$APP_NAME" ]]; then
    echo -e "${RED}ERROR: Provide an app name with -a <AppName>, or use --list-apps${NC}"
    echo ""
    echo "Examples:"
    echo "  $0 -h $WAS_HOST -u $SSH_USER -a MyWebApp"
    echo "  $0 -h $WAS_HOST -u $SSH_USER --list-apps"
    exit 1
fi

# ── SSH helper options ─────────────────────────────────────────────────────────
WSADMIN="$WAS_HOME/profiles/$PROFILE/bin/wsadmin.sh"
SSH_OPTS="-o StrictHostKeyChecking=no -o BatchMode=yes -p $SSH_PORT"
if [[ -f "$SSH_KEY" ]]; then
    SSH_OPTS="$SSH_OPTS -i $SSH_KEY"
fi

# ── Check SSH connectivity first ──────────────────────────────────────────────
echo -e "${CYAN}${BOLD}Connecting to ${WAS_HOST} as ${SSH_USER}...${NC}"
if ! ssh $SSH_OPTS "${SSH_USER}@${WAS_HOST}" "echo OK" &>/dev/null; then
    echo -e "${RED}ERROR: Cannot SSH into ${WAS_HOST}. Check host/user/key.${NC}"
    echo "  Tried: ssh ${SSH_OPTS} ${SSH_USER}@${WAS_HOST}"
    exit 1
fi
echo -e "${GREEN}✔ SSH connection OK${NC}"

###############################################################################
# MODE 1: List ALL applications
###############################################################################
if $LIST_APPS; then
    echo -e "${CYAN}${BOLD}Fetching all deployed applications from WAS...${NC}"

    # Write Jython to a temp file on remote via heredoc over SSH
    RAW=$(ssh $SSH_OPTS "${SSH_USER}@${WAS_HOST}" bash -s <<REMOTE_EOF
cat > /tmp/_was_list_apps.py << 'PYEOF'
import sys
try:
    apps = AdminControl.queryNames('type=Application,*')
    if not apps:
        print 'NO_APPS'
        sys.exit(0)
    for mbean in str(apps).split('\n'):
        mbean = mbean.strip()
        if not mbean:
            continue
        try:
            name  = AdminControl.getAttribute(mbean, 'name')
            state = AdminControl.getAttribute(mbean, 'state')
            answer = 'YES' if str(state).upper() == 'STARTED' else 'NO'
            print 'APP|' + str(name) + '|' + str(state) + '|' + answer
        except:
            pass
except Exception, e:
    print 'ERROR:' + str(e)
    sys.exit(1)
PYEOF
$WSADMIN -lang jython -conntype SOAP -host localhost -port $SOAP_PORT -f /tmp/_was_list_apps.py 2>/dev/null
rm -f /tmp/_was_list_apps.py
REMOTE_EOF
)

    echo ""
    printf "${CYAN}${BOLD}╔══════════════════════════════════════════════════════════════╗${NC}\n"
    printf "${CYAN}${BOLD}║   IBM WAS — All Deployed Applications                        ║${NC}\n"
    printf "${CYAN}${BOLD}║   Server: %-51s║${NC}\n" "$WAS_HOST"
    printf "${CYAN}╠═══════════════════════════════════╤═══════════╤══════════════╣${NC}\n"
    printf "${CYAN}%-35s │ %-9s │ %-12s${NC}\n" "  APPLICATION NAME" "  STATE" "  RUNNING?"
    printf "${CYAN}╠═══════════════════════════════════╪═══════════╪══════════════╣${NC}\n"

    FOUND=0
    while IFS='|' read -r tag name state answer; do
        [[ "$tag" != "APP" ]] && continue
        FOUND=1
        name=$(echo "$name" | xargs)
        state=$(echo "$state" | xargs)
        answer=$(echo "$answer" | xargs)
        if [[ "$answer" == "YES" ]]; then
            printf "  ${GREEN}%-33s${NC} │ ${GREEN}%-9s${NC} │  ${GREEN}${BOLD}%-10s${NC}\n" "$name" "$state" "$answer ✔"
        else
            printf "  ${RED}%-33s${NC} │ ${RED}%-9s${NC} │  ${RED}${BOLD}%-10s${NC}\n" "$name" "$state" "$answer ✘"
        fi
    done <<< "$RAW"

    if [[ $FOUND -eq 0 ]]; then
        printf "  ${YELLOW}No running applications found (or wsadmin could not connect)${NC}\n"
    fi

    printf "${CYAN}╚═══════════════════════════════════╧═══════════╧══════════════╝${NC}\n"
    echo ""
    exit 0
fi

###############################################################################
# MODE 2: Check ONE specific application
###############################################################################
echo -e "${CYAN}${BOLD}Checking application: ${APP_NAME}${NC}"

RAW=$(ssh $SSH_OPTS "${SSH_USER}@${WAS_HOST}" bash -s <<REMOTE_EOF
cat > /tmp/_was_check_app.py << PYEOF
import sys
app_name = '${APP_NAME}'
try:
    mbean = AdminControl.queryNames('type=Application,name=' + app_name + ',*')
    if not mbean:
        print 'STATUS:NOT_FOUND'
        sys.exit(1)
    state = AdminControl.getAttribute(mbean, 'state')
    print 'STATUS:' + str(state)
    if str(state).upper() == 'STARTED':
        sys.exit(0)
    else:
        sys.exit(1)
except Exception, e:
    print 'STATUS:ERROR:' + str(e)
    sys.exit(1)
PYEOF
$WSADMIN -lang jython -conntype SOAP -host localhost -port $SOAP_PORT -f /tmp/_was_check_app.py 2>/dev/null
rm -f /tmp/_was_check_app.py
REMOTE_EOF
)

STATUS_LINE=$(echo "$RAW" | grep "^STATUS:" | tail -1)
echo ""

# ── Print result box ──────────────────────────────────────────────────────────
printf "${CYAN}${BOLD}╔══════════════════════════════════════════════════════╗${NC}\n"
printf "${CYAN}${BOLD}║         IBM WAS — Application Status Check           ║${NC}\n"
printf "${CYAN}${BOLD}╠══════════════════════════════════════════════════════╣${NC}\n"
printf "${CYAN}║  Server      : %-37s║${NC}\n" "$WAS_HOST"
printf "${CYAN}║  Profile     : %-37s║${NC}\n" "$PROFILE"
printf "${CYAN}║  Application : %-37s║${NC}\n" "$APP_NAME"
printf "${CYAN}╠══════════════════════════════════════════════════════╣${NC}\n"

if echo "$STATUS_LINE" | grep -q "STATUS:STARTED"; then
    printf "${GREEN}${BOLD}║  Status      :  YES  ✔   Application is RUNNING     ║${NC}\n"
    RESULT="YES"
elif echo "$STATUS_LINE" | grep -q "STATUS:NOT_FOUND"; then
    printf "${YELLOW}${BOLD}║  Status      :  NOT_FOUND ⚠  App not deployed       ║${NC}\n"
    RESULT="NOT_FOUND"
elif echo "$STATUS_LINE" | grep -q "STATUS:ERROR"; then
    printf "${RED}${BOLD}║  Status      :  ERROR  ✘  Check wsadmin/SOAP port   ║${NC}\n"
    RESULT="ERROR"
else
    printf "${RED}${BOLD}║  Status      :  NO   ✘   Application is STOPPED     ║${NC}\n"
    RESULT="NO"
fi

printf "${CYAN}║  Time        : %-37s║${NC}\n" "$(date '+%H:%M:%S  %d-%m-%Y')"
printf "${CYAN}╚══════════════════════════════════════════════════════╝${NC}\n"
echo ""

# Plain output line (for use in other scripts)
echo "$RESULT"

# Exit code: 0 = RUNNING, 1 = STOPPED/ERROR (useful in automation/CI)
[[ "$RESULT" == "YES" ]] && exit 0 || exit 1
