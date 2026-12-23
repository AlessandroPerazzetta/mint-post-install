#!/bin/bash

show_usage() {
    cat <<'EOF'
Usage:
  ./install-packages.sh [OPTIONS]
  curl -s https://raw.githubusercontent.com/AlessandroPerazzetta/mint-post-install/main/install-packages.sh | bash -s -- [OPTIONS]

Options:
  -h, --help       Show this help message and exit.
      --none       Pre-deselect all optional modules.
      --upgrade    Run apt-get upgrade after apt-get update.
      --dir PATH   Use a local checkout at PATH for lib/ and modules/
                   instead of downloading them from GitHub.

Examples:
  ./install-packages.sh
  ./install-packages.sh --none
  ./install-packages.sh --upgrade
  ./install-packages.sh --none --upgrade
  curl -s https://raw.githubusercontent.com/AlessandroPerazzetta/mint-post-install/main/install-packages.sh | bash -s -- --help

  # Run the piped script but reuse a local clone (e.g. after editing modules)
  curl -s https://raw.githubusercontent.com/AlessandroPerazzetta/mint-post-install/main/install-packages.sh | bash -s -- --dir ~/Dev/github/mint-post-install
EOF
}

# ---------------------------------------------------------------------------
# Argument parsing (must run before any downloads or system changes)
# ---------------------------------------------------------------------------
ALL_OFF=false
DO_UPGRADE=false
LOCAL_DIR=""
while [[ $# -gt 0 ]]; do
    case "$1" in
        -h|--help)
            show_usage
            exit 0
            ;;
        --none)
            ALL_OFF=true
            shift
            ;;
        --upgrade)
            DO_UPGRADE=true
            shift
            ;;
        --dir)
            if [[ $# -lt 2 || -z "$2" ]]; then
                printf "Error: --dir requires a path argument\n\n" >&2
                show_usage >&2
                exit 2
            fi
            LOCAL_DIR="$2"
            shift 2
            ;;
        --dir=*)
            LOCAL_DIR="${1#--dir=}"
            if [[ -z "$LOCAL_DIR" ]]; then
                printf "Error: --dir requires a non-empty path\n\n" >&2
                show_usage >&2
                exit 2
            fi
            shift
            ;;
        *)
            printf "Error: unknown option '%s'\n\n" "$1" >&2
            show_usage >&2
            exit 2
            ;;
    esac
done

# ---------------------------------------------------------------------------
# Context detection: local clone vs pipe (curl | bash)
# ---------------------------------------------------------------------------
if [[ -n "${BASH_SOURCE[0]:-}" && -f "${BASH_SOURCE[0]}" ]]; then
    # Running from a local file: the script's own directory is the checkout.
    SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
    if [[ -n "$LOCAL_DIR" ]]; then
        SCRIPT_DIR="$(cd "$LOCAL_DIR" 2>/dev/null && pwd)" || {
            printf "Error: --dir path not found: %s\n" "$LOCAL_DIR" >&2
            exit 2
        }
    fi
else
    _remote_mode=true
    if [[ -n "$LOCAL_DIR" ]]; then
        # Piped run, but use a local checkout instead of downloading.
        SCRIPT_DIR="$(cd "$LOCAL_DIR" 2>/dev/null && pwd)" || {
            printf "Error: --dir path not found: %s\n" "$LOCAL_DIR" >&2
            exit 2
        }
        _remote_mode=false
    else
        SCRIPT_DIR="$(mktemp -d /tmp/mint-post-install.XXXXXX)"
        REMOTE_BRANCH="${MINT_BRANCH:-main}"
        REMOTE_BASE="https://raw.githubusercontent.com/AlessandroPerazzetta/mint-post-install/${REMOTE_BRANCH}"
        REMOTE_API_BASE="https://api.github.com/repos/AlessandroPerazzetta/mint-post-install"
    fi
fi

LIB_DIR="${SCRIPT_DIR}/lib"
MODULES_DIR="${SCRIPT_DIR}/modules"

if [[ "${_remote_mode:-false}" == "true" ]]; then
    mkdir -p "${LIB_DIR}" "${MODULES_DIR}"
    for f in colors.sh helpers.sh; do
        curl -fsSLo "${LIB_DIR}/${f}" "${REMOTE_BASE}/lib/${f}"
    done
    if [[ ! -s "${LIB_DIR}/colors.sh" || ! -s "${LIB_DIR}/helpers.sh" ]]; then
        printf "Error: failed to download lib/ files from %s\n" "${REMOTE_BASE}" >&2
        exit 1
    fi
else
    if [[ ! -d "${LIB_DIR}" || ! -d "${MODULES_DIR}" ]]; then
        printf "Error: '%s' does not look like a mint-post-install checkout (missing lib/ or modules/)\n" "${SCRIPT_DIR}" >&2
        exit 1
    fi
fi

# shellcheck source=lib/colors.sh
source "${LIB_DIR}/colors.sh"
# shellcheck source=lib/helpers.sh
source "${LIB_DIR}/helpers.sh"

CURRENT_USER=$(whoami)
detect_mint_version

printf "${YELLOW}------------------------------------------------------------------\n${NC}"
printf "${YELLOW}Starting ...\n${NC}"
printf "${YELLOW}------------------------------------------------------------------\n${NC}"

printf "${YELLOW}Updating system...\n${NC}"
sleep 1
sudo apt-get update
if $DO_UPGRADE; then
    sudo apt-get -y upgrade
else
    printf "${YELLOW}Skipping 'apt-get upgrade' (run with --upgrade to enable).\n${NC}"
fi

printf "${YELLOW}Install required packages...\n${NC}"
sleep 1



# sudo apt-get -y install build-essential apt-transport-https curl sshfs dialog git
# Entries can be "package" (binary==package) or "binary:package" when they differ
commands_to_check_exist=("build-essential" "apt-transport-https" "curl" "sshfs" "git" "jq" "pigz" "pbzip2" "pxz" "zip" "unzip" "rg:ripgrep")
for entry in "${commands_to_check_exist[@]}"; do
    if [[ "$entry" == *:* ]]; then
        cmd="${entry%%:*}"
        pkg="${entry##*:}"
    else
        cmd="$entry"
        pkg="$entry"
    fi
    # if ! command_exists $cmd; then
    if command_exists "$cmd" || command_exists_apt "$pkg"; then
        printf "${LGREEN}Command ${pkg} is already installed.\n${NC}"
    else
        printf "${LCYAN}Command ${pkg} not found. Installing... \n${NC}"
        sudo apt-get -y install "$pkg"
        printf "\n${NC}"
    fi
done
sleep 1

# Remote module discovery — deferred until curl and jq are guaranteed available
if [[ "${_remote_mode:-false}" == "true" ]]; then
    printf "${YELLOW}Fetching module list from remote...\n${NC}"
    _api_url="${REMOTE_API_BASE}/contents/modules?ref=${REMOTE_BRANCH}"
    _module_keys="$(curl -fsSL "${_api_url}" \
        | jq -r '.[] | select(.name | endswith(".sh")) | .name[:-3]')"
    if [[ -z "$_module_keys" ]]; then
        printf "${RED}ERROR: Failed to fetch module list from %s\n${NC}" "${_api_url}" >&2
        exit 1
    fi
    _total_modules=$(wc -l <<< "$_module_keys")
    _current_module=0
    printf "${YELLOW}Downloading %d modules...\n${NC}" "${_total_modules}"
    while IFS= read -r key; do
        _current_module=$(( _current_module + 1 ))
        printf "${LCYAN}[%d/%d] Downloading module: %s\n${NC}" "${_current_module}" "${_total_modules}" "${key}"
        curl -fsSLo "${MODULES_DIR}/${key}.sh" "${REMOTE_BASE}/modules/${key}.sh"
    done <<< "$_module_keys"
    printf "${LGREEN}All modules downloaded.\n${NC}"
fi

read dialog <<< "$(which whiptail dialog 2> /dev/null)"
[[ "$dialog" ]] || {
    printf "${LRED}Neither whiptail nor dialog found\n${NC}"
    exit 1
}

# Build ALL_OPTIONS dynamically from module metadata (# DESC / # DEFAULT / # ORDER / # REQUIRE headers)
ALL_OPTIONS=()
declare -A _mod_order=()
declare -A _mod_require=()
_opts_unsorted=()
for _mod_file in "${MODULES_DIR}"/*.sh; do
    [[ -f "$_mod_file" ]] || continue
    _key="$(basename "${_mod_file}" .sh)"
    _desc="$(grep -m1 '^# DESC:' "${_mod_file}" | sed 's/^# DESC:[[:space:]]*//')"
    _default="$(grep -m1 '^# DEFAULT:' "${_mod_file}" | sed 's/^# DEFAULT:[[:space:]]*//')"
    _order="$(grep -m1 '^# ORDER:' "${_mod_file}" | sed 's/^# ORDER:[[:space:]]*//')"
    _require="$(grep -m1 '^# REQUIRE:' "${_mod_file}" | sed 's/^# REQUIRE:[[:space:]]*//')"
    [[ -z "$_desc" ]] && _desc="$_key"
    [[ "$_default" != "on" && "$_default" != "off" ]] && _default="off"
    [[ "$_order" =~ ^[0-9]+$ ]] || _order="999"
    _opts_unsorted+=("${_order}|${_key}|${_desc}|${_default}")
    _mod_order["$_key"]="$_order"
    _mod_require["$_key"]="$_require"
done

# Sort menu entries by ORDER so the checklist reflects installation sequence
while IFS= read -r _line; do
    ALL_OPTIONS+=("${_line#*|}")   # strip leading "ORDER|"
done < <(printf '%s\n' "${_opts_unsorted[@]}" | sort -t'|' -k1,1n)

# Build options array for dialog/whiptail
options=()
for opt in "${ALL_OPTIONS[@]}"; do
    IFS='|' read -r key desc def <<< "$opt"
    if $ALL_OFF; then
        options+=("$key" "$desc" "off")
    else
        options+=("$key" "$desc" "$def")
    fi
done

cmd=("$dialog" --title "Automated packages installation" --backtitle "Mint Post Install" --separate-output --checklist "Select options:" 22 76 16)
choices=$("${cmd[@]}" "${options[@]}" 2>&1 >/dev/tty)
clear

if [ ${#choices} -gt 0 ]
then
    # Build a set of selected keys
    declare -A _selected=()
    for choice in $choices; do
        _selected["$choice"]=1
    done

    # Auto-include any REQUIRE dependencies not explicitly selected
    _changed=true
    while $_changed; do
        _changed=false
        for _key in "${!_selected[@]}"; do
            for _dep in ${_mod_require[$_key]:-}; do
                if [[ -z "${_selected[$_dep]:-}" ]]; then
                    printf "${YELLOW}Auto-including '${_dep}' required by '${_key}'.\n${NC}"
                    _selected["$_dep"]=1
                    _changed=true
                fi
            done
        done
    done

    # Sort selected keys by # ORDER value, then execute
    while IFS=' ' read -r _order _key; do
        module_file="${MODULES_DIR}/${_key}.sh"
        if [[ -f "${module_file}" ]]; then
            # shellcheck source=/dev/null
            source "${module_file}"
            fn_name="install_${_key//-/_}"
            if declare -f "${fn_name}" > /dev/null; then
                "${fn_name}"
            else
                printf "${RED}Module ${_key}: function ${fn_name} not found.\n${NC}"
            fi
        else
            printf "${RED}Module not found: ${module_file}\n${NC}"
        fi
    done < <(
        for _key in "${!_selected[@]}"; do
            printf '%s %s\n' "${_mod_order[$_key]:-999}" "$_key"
        done | sort -n
    )
else
    exit 0
fi
