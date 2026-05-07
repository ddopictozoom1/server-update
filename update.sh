#!/usr/bin/env bash
# =============================================================================
# update.sh — Ubuntu system updater with Composer/Laravel support
#
# Usage:
#   sudo ./update.sh [OPTIONS]
#
# Options:
#   -d, --dir <path>   Root directory to search for Laravel projects
#                      (default: /var/www)
#   -l, --log <path>   Log file path
#                      (default: /var/log/server-update/update.log)
#   -s, --system-only  Only run system (apt) updates, skip Composer/Laravel
#   -c, --composer-only Only run Composer/Laravel updates, skip apt
#   -h, --help         Show this help message
#
# Requirements:
#   - Run as root (or via sudo) for system updates
#   - composer must be installed for PHP/Laravel updates
# =============================================================================

set -euo pipefail

# ── Defaults ──────────────────────────────────────────────────────────────────
LARAVEL_ROOT="/var/www"
LOG_DIR="/var/log/server-update"
LOG_FILE="${LOG_DIR}/update.log"
RUN_SYSTEM=true
RUN_COMPOSER=true

# ── Colours ───────────────────────────────────────────────────────────────────
RED='\033[0;31m'
GREEN='\033[0;32m'
YELLOW='\033[1;33m'
CYAN='\033[0;36m'
BOLD='\033[1m'
RESET='\033[0m'

# ── Helpers ───────────────────────────────────────────────────────────────────
ts()   { date '+%Y-%m-%d %H:%M:%S'; }
log()  { echo -e "$(ts)  $*" | tee -a "${LOG_FILE}"; }
info() { log "${CYAN}[INFO]${RESET}  $*"; }
ok()   { log "${GREEN}[OK]${RESET}    $*"; }
warn() { log "${YELLOW}[WARN]${RESET}  $*"; }
err()  { log "${RED}[ERROR]${RESET} $*"; }
sep()  { log "${BOLD}$(printf '─%.0s' {1..70})${RESET}"; }

die() {
    err "$*"
    exit 1
}

usage() {
    # Print only the leading comment block (lines 2..first blank/non-comment)
    tail -n +2 "$0" | while IFS= read -r line; do
        [[ "${line}" =~ ^# ]] || break
        local stripped="${line#"#"}"   # drop leading '#'
        stripped="${stripped# }"        # drop one optional leading space
        echo "${stripped}"
    done
    exit 0
}

require_root() {
    [[ "${EUID}" -eq 0 ]] || die "This script must be run as root (use sudo)."
}

# ── Argument parsing ──────────────────────────────────────────────────────────
parse_args() {
    while [[ $# -gt 0 ]]; do
        case "$1" in
            -d|--dir)           LARAVEL_ROOT="${2:?'--dir requires a path'}"; shift 2 ;;
            -l|--log)           LOG_FILE="${2:?'--log requires a path'}";  shift 2 ;;
            -s|--system-only)   RUN_COMPOSER=false; shift ;;
            -c|--composer-only) RUN_SYSTEM=false;   shift ;;
            -h|--help)          usage ;;
            *) die "Unknown option: $1  (use --help for usage)" ;;
        esac
    done
    LOG_DIR="$(dirname "${LOG_FILE}")"
}

# ── Log initialisation ────────────────────────────────────────────────────────
init_log() {
    mkdir -p "${LOG_DIR}"
    touch "${LOG_FILE}"
    chmod 640 "${LOG_FILE}"
    sep
    info "Server update started"
    info "Log file : ${LOG_FILE}"
}

# ── 1. System update (apt) ────────────────────────────────────────────────────
run_system_update() {
    sep
    info "=== SYSTEM UPDATE (apt) ==="

    info "Running: apt-get update"
    if apt-get update -qq; then
        ok "Package lists refreshed."
    else
        die "apt-get update failed."
    fi

    info "Running: apt-get upgrade"
    if DEBIAN_FRONTEND=noninteractive apt-get upgrade -y \
            -o Dpkg::Options::="--force-confdef" \
            -o Dpkg::Options::="--force-confold"; then
        ok "Packages upgraded."
    else
        die "apt-get upgrade failed."
    fi

    info "Running: apt-get dist-upgrade"
    if DEBIAN_FRONTEND=noninteractive apt-get dist-upgrade -y \
            -o Dpkg::Options::="--force-confdef" \
            -o Dpkg::Options::="--force-confold"; then
        ok "Distribution packages upgraded."
    else
        warn "apt-get dist-upgrade encountered issues (non-fatal)."
    fi

    info "Running: apt-get autoremove"
    if apt-get autoremove -y; then
        ok "Unused packages removed."
    else
        warn "apt-get autoremove encountered issues (non-fatal)."
    fi

    info "Running: apt-get autoclean"
    if apt-get autoclean -y; then
        ok "Package cache cleaned."
    else
        warn "apt-get autoclean encountered issues (non-fatal)."
    fi

    ok "System update complete."
}

# ── 2. PHP update ─────────────────────────────────────────────────────────────
update_php() {
    sep
    info "=== PHP UPDATE ==="

    if command -v php &>/dev/null; then
        local php_version
        php_version=$(php -r 'echo PHP_VERSION;')
        ok "PHP version: ${php_version}"
    else
        warn "PHP not found on PATH — skipping PHP checks."
        return 0
    fi
}

# ── 3. Composer self-update ───────────────────────────────────────────────────
update_composer_binary() {
    sep
    info "=== COMPOSER SELF-UPDATE ==="

    if ! command -v composer &>/dev/null; then
        warn "composer not found on PATH — skipping Composer steps."
        return 1   # signal: composer unavailable
    fi

    local before after
    before=$(composer --version --no-ansi 2>/dev/null | head -1)
    info "Current: ${before}"

    if composer self-update --no-ansi 2>&1 | tee -a "${LOG_FILE}"; then
        after=$(composer --version --no-ansi 2>/dev/null | head -1)
        if [[ "${before}" != "${after}" ]]; then
            ok "Composer updated: ${before} → ${after}"
        else
            ok "Composer is already up to date (${after})."
        fi
    else
        warn "Composer self-update failed (non-fatal)."
    fi
}

# ── 4. Discover Laravel projects ──────────────────────────────────────────────
find_laravel_projects() {
    local root="${1}"
    # A Laravel project is identified by the presence of artisan + composer.json
    find "${root}" -maxdepth 4 -name "artisan" -type f \
        -exec dirname {} \; 2>/dev/null \
    | while read -r dir; do
        [[ -f "${dir}/composer.json" ]] && echo "${dir}"
    done
}

# ── 5. Update a single Laravel project ───────────────────────────────────────
update_laravel_project() {
    local project_dir="${1}"
    local project_name
    project_name="$(basename "${project_dir}")"

    sep
    info "--- Laravel project: ${project_name} (${project_dir})"

    # Detect the web-server user that owns the project (fallback: www-data)
    local owner
    owner=$(stat -c '%U' "${project_dir}" 2>/dev/null || echo "www-data")

    # Helper: run a command as the project owner
    run_as_owner() {
        if [[ "${EUID}" -eq 0 ]]; then
            sudo -u "${owner}" -- "$@"
        else
            "$@"
        fi
    }

    # --- composer install / update ---
    info "Composer: updating dependencies in ${project_dir}"
    if run_as_owner composer update \
            --no-interaction \
            --no-ansi \
            --prefer-dist \
            --optimize-autoloader \
            -d "${project_dir}" 2>&1 | tee -a "${LOG_FILE}"; then
        ok "Composer update succeeded for ${project_name}."
    else
        warn "Composer update failed for ${project_name} — skipping artisan steps."
        return 0
    fi

    # --- artisan maintenance / migration / cache ---
    local artisan="${project_dir}/artisan"

    info "Artisan: putting site into maintenance mode"
    run_as_owner php "${artisan}" down --retry=10 2>&1 | tee -a "${LOG_FILE}" || true

    info "Artisan: running database migrations"
    if run_as_owner php "${artisan}" migrate --force 2>&1 | tee -a "${LOG_FILE}"; then
        ok "Migrations complete."
    else
        warn "Migrations failed (non-fatal)."
    fi

    info "Artisan: clearing & caching application config/routes/views"
    run_as_owner php "${artisan}" optimize:clear   2>&1 | tee -a "${LOG_FILE}" || true
    run_as_owner php "${artisan}" config:cache     2>&1 | tee -a "${LOG_FILE}" || true
    run_as_owner php "${artisan}" route:cache      2>&1 | tee -a "${LOG_FILE}" || true
    run_as_owner php "${artisan}" view:cache       2>&1 | tee -a "${LOG_FILE}" || true
    run_as_owner php "${artisan}" event:cache      2>&1 | tee -a "${LOG_FILE}" || true

    # Filament-specific: re-publish assets if filament is installed
    if run_as_owner composer show filament/filament \
            --no-ansi -d "${project_dir}" &>/dev/null; then
        info "Filament detected — publishing assets"
        run_as_owner php "${artisan}" filament:assets \
            2>&1 | tee -a "${LOG_FILE}" || true
        run_as_owner php "${artisan}" filament:upgrade \
            2>&1 | tee -a "${LOG_FILE}" || true
    fi

    info "Artisan: bringing site back online"
    run_as_owner php "${artisan}" up 2>&1 | tee -a "${LOG_FILE}" || true

    ok "Laravel project ${project_name} updated successfully."
}

# ── 6. Composer lock / outdated report ───────────────────────────────────────
composer_outdated_report() {
    local project_dir="${1}"
    local project_name
    project_name="$(basename "${project_dir}")"
    local report_file
    report_file="${LOG_DIR}/outdated-${project_name}-$(date +%Y%m%d).txt"

    info "Generating outdated-packages report → ${report_file}"
    composer outdated \
        --no-ansi \
        --no-interaction \
        -d "${project_dir}" \
        > "${report_file}" 2>&1 || true
    ok "Report saved: ${report_file}"
}

# ── Main ──────────────────────────────────────────────────────────────────────
main() {
    parse_args "$@"
    require_root
    init_log

    # ── System updates ────────────────────────────────────────────────────────
    if "${RUN_SYSTEM}"; then
        run_system_update
        update_php
    fi

    # ── Composer / Laravel updates ────────────────────────────────────────────
    if "${RUN_COMPOSER}"; then
        update_composer_binary || {
            warn "Composer not available — skipping Laravel project updates."
            sep
            info "Server update finished (system only)."
            exit 0
        }

        if [[ ! -d "${LARAVEL_ROOT}" ]]; then
            warn "Laravel root '${LARAVEL_ROOT}' does not exist — skipping project updates."
        else
            info "Scanning for Laravel projects under ${LARAVEL_ROOT} …"
            mapfile -t projects < <(find_laravel_projects "${LARAVEL_ROOT}")

            if [[ ${#projects[@]} -eq 0 ]]; then
                warn "No Laravel projects found under ${LARAVEL_ROOT}."
            else
                info "Found ${#projects[@]} Laravel project(s)."
                for project in "${projects[@]}"; do
                    update_laravel_project  "${project}"
                    composer_outdated_report "${project}"
                done
            fi
        fi
    fi

    sep
    ok "All done. Full log: ${LOG_FILE}"
}

main "$@"
