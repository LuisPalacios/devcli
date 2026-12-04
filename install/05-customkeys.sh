#!/usr/bin/env bash
#
# Fase 05 — Atajos de teclado personalizados (custom_keys), sólo macOS.
# La de Windows es 05-customkeys.ps1; bootstrap.sh sólo lanza ésta en macOS.
#
# Instala dotfiles/custom_keys.lua en ~/.config/wezterm/custom_keys.lua: los
# atajos de iTerm2 en WezTerm, los mismos que en Windows con PowerToys. En
# macOS va siempre (sólo cambia atajos dentro de WezTerm); bootstrap.sh -k
# off deja de instalarlo, -k on vuelve a hacerlo y -k force lo reescribe
# aunque lo hayas editado. La elección se recuerda en
# ~/.config/devcli/state.json, igual que en Windows.
#
# Política «seed», la misma que en Windows: escribe si el destino no existe,
# si sigue igual a lo que devcli desplegó la última vez o si nunca lo
# desplegó devcli (con copia de seguridad). Si lo cambiaste, avisa y no lo
# toca. -k off no borra nada (ver docs/desinstalar.md).
#
# Sale con: 0 = ok, 1 = aviso, 2 = error.

set -uo pipefail

# shellcheck disable=SC1091
source "$(dirname "${BASH_SOURCE[0]}")/env.sh"
# shellcheck disable=SC1091
source "$(dirname "${BASH_SOURCE[0]}")/utils.sh"

ux_init

PHASE_TITLE="Atajos de teclado"
SRC_LUA="$(cd "$(dirname "${BASH_SOURCE[0]}")/../dotfiles" && pwd)/custom_keys.lua"
# Rutas sobrescribibles para probar la fase sin tocar el sistema real.
STATE_FILE="${DEVCLI_STATE_FILE:-$HOME/.config/devcli/state.json}"
BACKUP_ROOT="${DEVCLI_BACKUP_ROOT:-$HOME/.config/devcli/backups}"
WEZTERM_DIR="${DEVCLI_WEZTERM_DIR:-$HOME/.config/wezterm}"
DST_LUA="$WEZTERM_DIR/custom_keys.lua"
STATE_KEY="wezterm/custom_keys.lua"

ux_phase_begin "${PHASE_NUM:-5}" "${PHASE_TOTAL:-5}" "$PHASE_TITLE"

_fail() {
  ux_error "$1"
  ux_phase_end fail
  exit 2
}

if [[ "${OS_TYPE:-}" != "macos" ]]; then
  ux_phase_end ok "no aplica (sólo macOS)"
  exit 0
fi
command -v jq >/dev/null 2>&1 || _fail "jq es requerido pero no está instalado"
[[ -f "$SRC_LUA" ]] || _fail "fichero fuente no encontrado: $SRC_LUA"

warned=0

# ─── Estado persistente ────────────────────────────────────────────────────

state='{}'
if [[ -f "$STATE_FILE" ]]; then
  if state="$(jq -e 'if type == "object" then . else error("no es un objeto") end' "$STATE_FILE" 2>/dev/null)"; then
    :
  else
    state='{}'
    ux_warn "estado ilegible ($(_tilde "$STATE_FILE")), se rehace"
    warned=1
  fi
fi
# customKeys y customKeys.deployed siempre como objetos.
state="$(printf '%s' "$state" | jq '
  .customKeys |= (if type == "object" then . else {} end)
  | .customKeys.deployed |= (if type == "object" then . else {} end)')"

save_state() {
  dry_run_active && return 0
  mkdir -p "$(dirname "$STATE_FILE")" &&
    printf '%s\n' "$state" >"$STATE_FILE.tmp" &&
    mv -f "$STATE_FILE.tmp" "$STATE_FILE"
}

mode="$(printf '%s' "${DEVCLI_CUSTOM_KEYS:-}" | tr '[:upper:]' '[:lower:]')"
case "$mode" in
  on|force) state="$(printf '%s' "$state" | jq '.customKeys.enabled = true')" ;;
  off)      state="$(printf '%s' "$state" | jq '.customKeys.enabled = false')" ;;
  "")       ;;
  *)        _fail "valor de -k no válido: $mode (on | off | force)" ;;
esac
# En macOS, sin elección guardada, la capa está activa.
enabled="$(printf '%s' "$state" | jq -r 'if .customKeys.enabled == false then "false" else "true" end')"
force=0
[[ "$mode" == "force" ]] && force=1

save_state || _fail "no se pudo guardar $(_tilde "$STATE_FILE")"

if [[ "$enabled" != "true" ]]; then
  dry_run_active && dry_note aviso "custom_keys.lua no se instala (desactivado con -k off; -k on lo vuelve a activar)"
  ux_phase_end ok "desactivada (bootstrap.sh -k on)"
  exit 0
fi

# ─── Política seed ─────────────────────────────────────────────────────────

# Mismo formato que la fase de Windows: SHA-256 en hexadecimal mayúsculas.
_sha256() {
  shasum -a 256 "$1" | awk '{ print toupper($1) }'
}

backup_dir=""
_backup() {
  local src="$1" name="$2"
  if [[ -z "$backup_dir" ]]; then
    backup_dir="$BACKUP_ROOT/custom-keys-$(date +%Y%m%d-%H%M%S)"
    mkdir -p "$backup_dir" || return 1
  fi
  cp -p "$src" "$backup_dir/$name"
}

# Devuelve en $seed_status: created | unchanged | updated | replaced | kept | forced
seed_status=""
seed_file() {
  local src="$1" dst="$2" key="$3"
  local new_hash recorded current
  new_hash="$(_sha256 "$src")" || return 1
  recorded="$(printf '%s' "$state" | jq -r --arg k "$key" '.customKeys.deployed[$k] // ""')"
  seed_status="created"

  if [[ -f "$dst" ]]; then
    current="$(_sha256 "$dst")" || return 1
    if [[ "$current" == "$new_hash" ]]; then
      seed_status="unchanged"
      state="$(printf '%s' "$state" | jq --arg k "$key" --arg h "$new_hash" '.customKeys.deployed[$k] = $h')"
      return 0
    fi
    if [[ -n "$recorded" && "$current" != "$recorded" ]]; then
      seed_status="kept"
      [[ $force -eq 1 ]] || return 0
      seed_status="forced"
    elif [[ -n "$recorded" ]]; then
      seed_status="updated"
    else
      seed_status="replaced"   # existía y devcli nunca lo desplegó
    fi
  fi

  if dry_run_active; then
    case "$seed_status" in
      created)  dry_note home "$(_tilde "$dst") ← dotfiles/$(basename "$src")" ;;
      updated)  dry_note home "$(_tilde "$dst") ← dotfiles/$(basename "$src") (actualiza el que desplegó devcli, con copia)" ;;
      replaced) dry_note home "$(_tilde "$dst") ← dotfiles/$(basename "$src") (sustituye uno que no desplegó devcli, con copia)" ;;
      forced)   dry_note home "$(_tilde "$dst") ← dotfiles/$(basename "$src") (-k force: pisa tus cambios, con copia)" ;;
    esac
    [[ "$seed_status" == "created" ]] || dry_note home "$(_tilde "$BACKUP_ROOT")/custom-keys-<fecha>/ (copia de seguridad)"
    return 0
  fi

  if [[ -f "$dst" ]]; then
    _backup "$dst" "$(basename "$dst")" || return 1
  else
    mkdir -p "$(dirname "$dst")" || return 1
  fi
  cp -f "$src" "$dst" || return 1
  state="$(printf '%s' "$state" | jq --arg k "$key" --arg h "$new_hash" '.customKeys.deployed[$k] = $h')"
}

ux_progress 1 1 "custom_keys.lua"
seed_file "$SRC_LUA" "$DST_LUA" "$STATE_KEY" || _fail "no se pudo instalar $(_tilde "$DST_LUA")"
if [[ "$seed_status" == "kept" ]]; then
  ux_warn "custom_keys.lua editado a mano: no se toca (bootstrap.sh -k force lo reescribe, con copia)"
  warned=1
  dry_run_active && dry_note aviso "$(_tilde "$DST_LUA") editado a mano: no se tocaría (-k force lo reescribe)"
fi

state="$(printf '%s' "$state" | jq --arg t "$(date +%Y-%m-%dT%H:%M:%S)" '.customKeys.lastRun = $t')"
if ! save_state; then
  ux_warn "no se pudo guardar $(_tilde "$STATE_FILE")"
  warned=1
fi

details="custom_keys.lua: $seed_status"
[[ -n "$backup_dir" ]] && details="$details · copia en $(_tilde "$backup_dir")"
if [[ $warned -eq 1 ]]; then
  ux_phase_end warn "$details"
  exit 1
fi
ux_phase_end ok "$details"
exit 0
