#!/bin/bash

osType="$1"

if [[ -z "${osType}" ]]; then
    echo "Usage: configure_codex.sh <linux|mac>"
    exit 1
fi

replace_managed_block() {
    targetFile="$1"
    beginMarker="$2"
    endMarker="$3"
    tmpFile="${targetFile}.tmp"

    mkdir -p "$(dirname "${targetFile}")"
    touch "${targetFile}"
    awk -v begin="${beginMarker}" -v end="${endMarker}" '
        $0 == begin { skip = 1; next }
        $0 == end { skip = 0; next }
        !skip { print }
    ' "${targetFile}" > "${tmpFile}" && mv "${tmpFile}" "${targetFile}"

    {
        printf "\n%s\n" "${beginMarker}"
        cat
        printf "%s\n" "${endMarker}"
    } >> "${targetFile}"
}

set_root_toml_value() {
    targetFile="$1"
    settingName="$2"
    settingValue="$3"
    tmpFile="${targetFile}.tmp"

    mkdir -p "$(dirname "${targetFile}")"
    touch "${targetFile}"
    awk -v name="${settingName}" -v value="${settingValue}" '
        BEGIN {
            print name " = " value
            inRoot = 1
        }
        inRoot && /^[[:space:]]*\[/ { inRoot = 0 }
        inRoot {
            candidate = $0
            sub(/=.*/, "", candidate)
            gsub(/[[:space:]]/, "", candidate)
            if (candidate == name) {
                next
            }
        }
        { print }
    ' "${targetFile}" > "${tmpFile}" && mv "${tmpFile}" "${targetFile}"
}

# Codex rewrites config.toml in its own layout and indents nested table headers
# (`  [mcp_servers.drawio]`), so the setters compare a header line without its
# surrounding whitespace. Matching the raw line would miss such a table, append
# a second one with the same name, and leave a file that TOML rejects.
tomlHeaderFunction='
    function header(line) {
        sub(/^[[:space:]]+/, "", line)
        sub(/[[:space:]]+$/, "", line)
        return line
    }
'

set_toml_table_value() {
    targetFile="$1"
    tableName="$2"
    settingName="$3"
    settingValue="$4"
    tmpFile="${targetFile}.tmp"

    mkdir -p "$(dirname "${targetFile}")"
    touch "${targetFile}"
    awk -v table="${tableName}" -v name="${settingName}" -v value="${settingValue}" "${tomlHeaderFunction}"'
        function printSetting() {
            print name " = " value
        }
        function flushPendingBlankLines() {
            while (pendingBlankLines > 0) {
                print ""
                pendingBlankLines--
            }
        }
        header($0) == "[" table "]" {
            foundTable = 1
            inTargetTable = 1
            pendingBlankLines = 0
            print
            next
        }
        inTargetTable && skippingArray {
            if ($0 ~ /^[[:space:]]*\]/) {
                skippingArray = 0
            }
            next
        }
        inTargetTable && /^[[:space:]]*$/ {
            pendingBlankLines++
            next
        }
        inTargetTable && /^[[:space:]]*\[/ {
            printSetting()
            print ""
            pendingBlankLines = 0
            inTargetTable = 0
        }
        inTargetTable {
            candidate = $0
            sub(/=.*/, "", candidate)
            gsub(/[[:space:]]/, "", candidate)
            if (candidate == name) {
                if ($0 ~ /=[[:space:]]*\[/ && $0 !~ /\][[:space:]]*$/) {
                    skippingArray = 1
                }
                pendingBlankLines = 0
                next
            }
            flushPendingBlankLines()
            print
            next
        }
        { print }
        END {
            if (inTargetTable) {
                printSetting()
            } else if (!foundTable) {
                print ""
                print "[" table "]"
                printSetting()
            }
        }
    ' "${targetFile}" > "${tmpFile}" && mv "${tmpFile}" "${targetFile}"
}

remove_toml_table_value() {
    targetFile="$1"
    tableName="$2"
    settingName="$3"
    tmpFile="${targetFile}.tmp"

    [[ -f "${targetFile}" ]] || return
    awk -v table="${tableName}" -v name="${settingName}" "${tomlHeaderFunction}"'
        /^[[:space:]]*\[/ { inTargetTable = (header($0) == "[" table "]") }
        inTargetTable {
            candidate = $0
            sub(/=.*/, "", candidate)
            gsub(/[[:space:]]/, "", candidate)
            if (candidate == name) {
                next
            }
        }
        { print }
    ' "${targetFile}" > "${tmpFile}" && mv "${tmpFile}" "${targetFile}"
}

# Drops every `[[name]]` table of an array of tables, together with its keys.
remove_toml_array_of_tables() {
    targetFile="$1"
    arrayName="$2"
    tmpFile="${targetFile}.tmp"

    [[ -f "${targetFile}" ]] || return
    awk -v name="${arrayName}" "${tomlHeaderFunction}"'
        /^[[:space:]]*\[/ { inArrayTable = (header($0) == "[[" name "]]") }
        !inArrayTable { print }
    ' "${targetFile}" > "${tmpFile}" && mv "${tmpFile}" "${targetFile}"
}

# Earlier versions of this script wrote the whole configuration as one block
# between "# BEGIN/END MANTRA CODEX CONFIG" markers, with dotted root keys such
# as `features.apps = true`. The setters below write `[features]` and
# `[tool_suggest]` tables instead, and TOML rejects a table next to dotted keys
# that define the same table. Every root key of the old block is set again
# below, so the migration drops the block's root section and both markers, and
# keeps its tables (`[mcp_servers.*]`, and `[projects.*]` added by Codex).
migrate_legacy_codex_config() {
    targetFile="$1"
    beginMarker="# BEGIN MANTRA CODEX CONFIG"
    endMarker="# END MANTRA CODEX CONFIG"
    tmpFile="${targetFile}.tmp"
    backupFile="${targetFile}.before-migration"

    if [[ ! -f "${targetFile}" ]] || ! grep -qxF "${beginMarker}" "${targetFile}"; then
        return
    fi

    echo "Migrating the legacy Codex configuration block (backup: ${backupFile})..."
    cp "${targetFile}" "${backupFile}" || exit 1
    awk -v begin="${beginMarker}" -v end="${endMarker}" '
        $0 == begin { inLegacyRoot = 1; next }
        $0 == end { inLegacyRoot = 0; next }
        inLegacyRoot && /^[[:space:]]*\[[^[:space:]]/ && !/=/ { inLegacyRoot = 0 }
        !inLegacyRoot { print }
    ' "${targetFile}" > "${tmpFile}" && mv "${tmpFile}" "${targetFile}"
}

install_codex_plugin() {
    pluginSelector="$1"

    codexPlugins=$(codex plugin list --json 2>/dev/null)

    if jq -e --arg pluginId "${pluginSelector}" \
            'any(.installed[]; .pluginId == $pluginId)' >/dev/null <<< "${codexPlugins}"; then
        echo "Codex plugin already installed: ${pluginSelector}"
        return
    fi

    echo "Installing Codex plugin: ${pluginSelector}"
    if ! codex plugin add "${pluginSelector}" --json >/dev/null 2>&1; then
        echo "Could not install ${pluginSelector} automatically. Install it later from Codex with /plugins."
    fi
}

remove_codex_plugin() {
    pluginSelector="$1"

    codexPlugins=$(codex plugin list --json 2>/dev/null)

    if jq -e --arg pluginId "${pluginSelector}" \
            'any(.installed[]; .pluginId == $pluginId)' >/dev/null <<< "${codexPlugins}"; then
        echo "Removing Codex plugin: ${pluginSelector}"
        codex plugin remove "${pluginSelector}" --json >/dev/null
    fi
}

echo "Installing or updating Codex CLI (OpenAI's terminal-based AI coding agent)..."
# An installed Codex is updated too: Codex changes its configuration and plugin
# marketplaces quickly, so an old version can ignore or reject what this script
# writes. npm installs the latest release whether or not one is installed.
if [[ "${osType}" = "mac" ]]; then
    if brew list --cask codex >/dev/null 2>&1; then
        brew upgrade --cask codex
    else
        brew install --cask codex
    fi
elif [[ "${osType}" = "linux" ]]; then
    sudo npm install -g @openai/codex@latest
else
    echo "Unsupported OS type for Codex setup: ${osType}"
    exit 1
fi

echo "Configuring Codex defaults..."
codexHome="${HOME}/.codex"
codexConfigFile="${codexHome}/config.toml"
mkdir -p "${codexHome}/rules"
migrate_legacy_codex_config "${codexConfigFile}"

# Primary model and reasoning defaults. This mirrors the Claude Code "opus"
# preference with Codex's strongest default model.
set_root_toml_value "${codexConfigFile}" "model" '"gpt-5.6"'
set_root_toml_value "${codexConfigFile}" "review_model" '"gpt-5.6"'
set_root_toml_value "${codexConfigFile}" "model_context_window" "1050000"
set_root_toml_value "${codexConfigFile}" "model_reasoning_effort" '"xhigh"'
set_root_toml_value "${codexConfigFile}" "plan_mode_reasoning_effort" '"xhigh"'
set_root_toml_value "${codexConfigFile}" "model_verbosity" '"high"'
set_root_toml_value "${codexConfigFile}" "personality" '"pragmatic"'

# Mirror Claude Code's bypassPermissions workflow: no command approval prompts
# or Codex sandbox restrictions. Repository instructions still define task scope.
set_root_toml_value "${codexConfigFile}" "approval_policy" '"never"'
set_root_toml_value "${codexConfigFile}" "sandbox_mode" '"danger-full-access"'
set_root_toml_value "${codexConfigFile}" "web_search" '"live"'

# Let Codex consume existing Claude-oriented repository guidance while repos
# are gradually migrated to AGENTS.md.
set_root_toml_value "${codexConfigFile}" "project_doc_fallback_filenames" '["CLAUDE.md"]'
set_root_toml_value "${codexConfigFile}" "project_doc_max_bytes" "65536"

# Codex-specific quality-of-life features.
set_toml_table_value "${codexConfigFile}" "features" "apps" "true"
set_toml_table_value "${codexConfigFile}" "features" "hooks" "true"
# Subagents: `multi_agent` is deprecated (and on by default), so setting it only
# triggers a startup warning. Its stable successor `multi_agent_v2` is off by
# default and is enabled here; the old key is dropped from earlier runs.
remove_toml_table_value "${codexConfigFile}" "features" "multi_agent"
set_toml_table_value "${codexConfigFile}" "features" "multi_agent_v2" "true"
set_toml_table_value "${codexConfigFile}" "features" "shell_snapshot" "true"

# Codex must not keep cross-session memories (chat history in sessions/ and
# history.jsonl stays). The feature flag is the master switch; the [memories]
# keys additionally stop both writing new memory inputs and injecting existing
# ones, so memory stays off even if the flag is later flipped on or its
# default changes. Docs: https://learn.chatgpt.com/docs/customization/memories
set_toml_table_value "${codexConfigFile}" "features" "memories" "false"
set_toml_table_value "${codexConfigFile}" "memories" "generate_memories" "false"
set_toml_table_value "${codexConfigFile}" "memories" "use_memories" "false"

# Codex saves both lists below as arrays of tables, one
# `[[tool_suggest.discoverables]]` block per entry. TOML rejects such an array
# next to the inline `discoverables = [...]` written here, so the blocks are
# dropped first; the inline value carries every entry the mantra owns.
remove_toml_array_of_tables "${codexConfigFile}" "tool_suggest.discoverables"
remove_toml_array_of_tables "${codexConfigFile}" "tool_suggest.disabled_tools"

# Offer both close Claude equivalents and useful Codex-specific capabilities.
set_toml_table_value "${codexConfigFile}" "tool_suggest" "discoverables" '[{ type = "plugin", id = "browser@openai-bundled" }, { type = "plugin", id = "chrome@openai-bundled" }, { type = "plugin", id = "computer-use@openai-bundled" }, { type = "plugin", id = "github@openai-curated-remote" }, { type = "plugin", id = "codex-security@openai-curated-remote" }, { type = "plugin", id = "build-web-apps@openai-curated-remote" }, { type = "plugin", id = "openai-developers@openai-curated-remote" }, { type = "plugin", id = "superpowers@openai-curated-remote" }, { type = "plugin", id = "cloudflare@openai-curated-remote" }]'

# Do not suggest Figma even if it is present in a configured marketplace.
set_toml_table_value "${codexConfigFile}" "tool_suggest" "disabled_tools" '[{ type = "plugin", id = "figma@openai-curated-remote" }]'

# Update only the owned MCP keys so Codex can retain per-server state such as
# enabled/disabled flags alongside the mantra defaults.
set_toml_table_value "${codexConfigFile}" "mcp_servers.context7" "command" '"npx"'
set_toml_table_value "${codexConfigFile}" "mcp_servers.context7" "args" '["-y", "@upstash/context7-mcp"]'
set_toml_table_value "${codexConfigFile}" "mcp_servers.context7" "startup_timeout_sec" "60"
set_toml_table_value "${codexConfigFile}" "mcp_servers.context7" "tool_timeout_sec" "120"
set_toml_table_value "${codexConfigFile}" "mcp_servers.context7" "required" "true"

set_toml_table_value "${codexConfigFile}" "mcp_servers.openaiDeveloperDocs" "url" '"https://developers.openai.com/mcp"'
set_toml_table_value "${codexConfigFile}" "mcp_servers.openaiDeveloperDocs" "startup_timeout_sec" "30"
set_toml_table_value "${codexConfigFile}" "mcp_servers.openaiDeveloperDocs" "tool_timeout_sec" "120"
set_toml_table_value "${codexConfigFile}" "mcp_servers.openaiDeveloperDocs" "required" "true"

set_toml_table_value "${codexConfigFile}" "mcp_servers.drawio" "command" '"npx"'
set_toml_table_value "${codexConfigFile}" "mcp_servers.drawio" "args" '["-y", "@drawio/mcp"]'
set_toml_table_value "${codexConfigFile}" "mcp_servers.drawio" "startup_timeout_sec" "60"
set_toml_table_value "${codexConfigFile}" "mcp_servers.drawio" "tool_timeout_sec" "120"
set_toml_table_value "${codexConfigFile}" "mcp_servers.drawio" "required" "true"

set_toml_table_value "${codexConfigFile}" "mcp_servers.playwright" "command" '"npx"'
set_toml_table_value "${codexConfigFile}" "mcp_servers.playwright" "args" '["-y", "@playwright/mcp@latest"]'
set_toml_table_value "${codexConfigFile}" "mcp_servers.playwright" "startup_timeout_sec" "60"
set_toml_table_value "${codexConfigFile}" "mcp_servers.playwright" "tool_timeout_sec" "120"
set_toml_table_value "${codexConfigFile}" "mcp_servers.playwright" "required" "true"

set_toml_table_value "${codexConfigFile}" "mcp_servers.chrome_devtools" "command" '"npx"'
set_toml_table_value "${codexConfigFile}" "mcp_servers.chrome_devtools" "args" '["-y", "chrome-devtools-mcp"]'
set_toml_table_value "${codexConfigFile}" "mcp_servers.chrome_devtools" "startup_timeout_sec" "60"
set_toml_table_value "${codexConfigFile}" "mcp_servers.chrome_devtools" "tool_timeout_sec" "120"
set_toml_table_value "${codexConfigFile}" "mcp_servers.chrome_devtools" "required" "true"

echo "Configuring Codex global instructions..."
codexInstructionsFile="${codexHome}/AGENTS.md"
replace_managed_block "${codexInstructionsFile}" "<!-- BEGIN MANTRA CODEX INSTRUCTIONS -->" "<!-- END MANTRA CODEX INSTRUCTIONS -->" << 'EOF'
When working on software, include brief educational insights about important
implementation choices and codebase patterns, matching Claude Code's
explanatory output style.
EOF

echo "Configuring Codex command approval rules..."
codexRulesFile="${codexHome}/rules/default.rules"
replace_managed_block "${codexRulesFile}" "# BEGIN MANTRA CODEX RULES" "# END MANTRA CODEX RULES" << 'EOF'
# Prompt-free approvals for common read-only or validation commands that often
# need to run outside the sandbox because they hit the network, package indexes,
# or GitHub. Keep filesystem-wide search commands sandboxed instead of globally
# allowlisting them here.
prefix_rule(pattern=["docker", "compose", "config"], decision="allow")
prefix_rule(pattern=["docker", "compose", "ps"], decision="allow")
prefix_rule(pattern=["docker", "info"], decision="allow")
prefix_rule(pattern=["gh", "pr", "view"], decision="allow")
prefix_rule(pattern=["gh", "run", "list"], decision="allow")
prefix_rule(pattern=["gh", "run", "view"], decision="allow")
prefix_rule(pattern=["npm", "view"], decision="allow")
prefix_rule(pattern=["pnpm", "list"], decision="allow")
prefix_rule(pattern=["pnpm", "outdated"], decision="allow")
prefix_rule(pattern=["pnpm", "why"], decision="allow")
prefix_rule(pattern=["brew", "info"], decision="allow")
prefix_rule(pattern=["brew", "list"], decision="allow")
prefix_rule(pattern=["brew", "outdated"], decision="allow")
prefix_rule(pattern=["brew", "search"], decision="allow")
prefix_rule(pattern=["apt", "list"], decision="allow")
prefix_rule(pattern=["apt", "search"], decision="allow")
prefix_rule(pattern=["apt", "show"], decision="allow")
prefix_rule(pattern=["apt-cache"], decision="allow")
prefix_rule(pattern=["snap", "find"], decision="allow")
prefix_rule(pattern=["snap", "info"], decision="allow")
prefix_rule(pattern=["sdk", "list"], decision="allow")
EOF

echo "Configuring Codex status reporting in the iTerm2 tab bar..."
# iTerm2's Claude Code integration installs `cc-status` and symlinks it into
# ~/.config/iterm2. That helper reads a hook payload on stdin, maps its
# `hook_event_name` onto the tab status indicator (working/waiting/idle) and
# shells out to iTerm2's `it2` CLI. Codex emits the same event names as Claude
# Code, so codex_iterm_status.sh forwards the payload to that helper instead of
# reimplementing the mapping; the wrapper only adds the `{}` stdout that Codex
# demands from Stop/SubagentStop/Interrupt hooks. Outside an iTerm2 session
# cc-status does nothing, which keeps the hooks harmless in other terminals.
# Codex nests the event names under a top-level "hooks" key (see HooksFile in
# codex-rs/config/src/hook_config.rs), and the file is parsed with
# deny_unknown_fields - so a stray top-level key aborts the whole config.
codexHooksFile="${codexHome}/hooks.json"
ccStatusBinary="${HOME}/.config/iterm2/cc-status"
codexStatusHook="${HOME}/scripts/codex_iterm_status.sh"
if [[ "${osType}" = "mac" ]] && [[ -x "${ccStatusBinary}" ]] && [[ -x "${codexStatusHook}" ]]; then
    if [[ ! -s "${codexHooksFile}" ]]; then
        echo '{}' > "${codexHooksFile}"
    fi
    codexHooksTmpFile="${codexHooksFile}.tmp"
    # Replace only the handler entries that already point at cc-status, so
    # hooks added by hand on the same events survive re-runs of the mantra.
    # SessionEnd (like Interrupt) is capped at 3s by Codex and warns on a larger
    # value - see normalize_command_hook in codex-rs/hooks/src/engine/discovery.rs.
    # cc-status returns in well under a second either way.
    if jq --arg cc "${codexStatusHook}" '
        .description //= "iTerm2 tab status reporting, installed by the mantra"
        | reduce ["SessionStart", "UserPromptSubmit", "PreToolUse", "PostToolUse",
                  "PermissionRequest", "SubagentStop", "Stop", "SessionEnd"][] as $event
            (.; .hooks[$event] = (((.hooks[$event] // []) | map(select([.hooks[]?.command] | index($cc) | not)))
                                  + [{"hooks": [{"type": "command", "command": $cc,
                                                 "timeout": (if $event == "SessionEnd" then 3 else 5 end)}]}]))
    ' "${codexHooksFile}" > "${codexHooksTmpFile}"; then
        mv "${codexHooksTmpFile}" "${codexHooksFile}"
        echo "Codex will now report its status to the iTerm2 tab. Codex asks to trust changed hooks on its next start."
    else
        echo "Could not update ${codexHooksFile}. Wire the Codex status hooks manually."
        rm -f "${codexHooksTmpFile}"
    fi
else
    echo "Skipping Codex tab status: needs macOS, iTerm2's cc-status helper (${ccStatusBinary}) and ${codexStatusHook}."
fi
if command -v codex >/dev/null 2>&1; then
    remove_codex_plugin "figma@openai-curated-remote"

    # OpenAI-curated plugins come from the `openai-curated-remote` marketplace,
    # which Codex lists only for a signed-in account (run `codex login` first).
    # Not every plugin is offered on every platform (on Linux, browser, chrome,
    # computer-use and cloudflare are not), so a failed install only prints a hint.
    echo "Installing Claude-equivalent and Codex-specific plugins..."
    install_codex_plugin "browser@openai-bundled"
    install_codex_plugin "chrome@openai-bundled"
    install_codex_plugin "computer-use@openai-bundled"
    install_codex_plugin "github@openai-curated-remote"
    install_codex_plugin "codex-security@openai-curated-remote"
    install_codex_plugin "build-web-apps@openai-curated-remote"
    install_codex_plugin "openai-developers@openai-curated-remote"
    install_codex_plugin "superpowers@openai-curated-remote"
    install_codex_plugin "cloudflare@openai-curated-remote"
fi

echo "Codex setup complete. Run 'codex login' later to authenticate on this machine."
