#!/usr/bin/env bash
# Import cron environment entries without eval/xargs. Never run bare `export`
# on an empty result, because Bash would print all exported variables/secrets.
load_cron_environment() {
  local env_file="${1:-/etc/environment}"
  local entry

  [ -f "$env_file" ] || return 0
  while IFS= read -r entry || [ -n "$entry" ]; do
    [[ "$entry" =~ ^[A-Za-z_][A-Za-z0-9_]*= ]] || continue
    export "$entry"
  done < "$env_file"
}
