import Foundation

enum ShellIntegrationScripts {
    /// The startup file bash is given with `--rcfile`. It first does what a login shell
    /// would (bash skips that when handed an rcfile), then reports prompts and command
    /// starts. bash cannot open a Unix socket itself, so each report runs the CLI; that is
    /// done in the foreground so reports arrive in order. Works on the bash 3.2 macOS ships.
    static let bashRC = #"""
    [ -f /etc/profile ] && . /etc/profile
    if [ -f "$HOME/.bash_profile" ]; then . "$HOME/.bash_profile"
    elif [ -f "$HOME/.bash_login" ]; then . "$HOME/.bash_login"
    elif [ -f "$HOME/.profile" ]; then . "$HOME/.profile"
    fi

    if [ -n "$VMUX_SURFACE_ID" ] && [ -n "$VMUX_SOCKET_PATH" ] && [ -x "${VMUX_CLI_PATH:-}" ]; then
      __vmux_at_prompt=0
      __vmux_cmd_start=0
      __vmux_cmd_text=""
      __vmux_prompt() {
        local __vmux_status=$?
        "$VMUX_CLI_PATH" shell-report prompt "$__vmux_status" >/dev/null 2>&1
        if [ "$__vmux_at_prompt" = 0 ] && [ -n "$__vmux_cmd_text" ]; then
          local elapsed=$(( SECONDS - __vmux_cmd_start ))
          if [ "$elapsed" -ge "${VMUX_NOTIFY_MIN_SECONDS:-10}" ]; then
            local clean="${__vmux_cmd_text//[[:cntrl:]]/ }"
            clean="${clean//;/,}"
            printf '\033]99;vmux-cmd;%d;%d;%s\007' "$__vmux_status" "$elapsed" "${clean:0:72}"
          fi
        fi
        __vmux_cmd_text=""
        __vmux_at_prompt=1
        return $__vmux_status
      }
      __vmux_debug() {
        # Fires before every simple command; only the first one after a prompt counts.
        [ "$__vmux_at_prompt" = 1 ] || return 0
        [ -z "${COMP_LINE:-}" ] || return 0
        case "$BASH_COMMAND" in __vmux_prompt*) return 0 ;; esac
        __vmux_at_prompt=0
        __vmux_cmd_start=$SECONDS
        __vmux_cmd_text="$BASH_COMMAND"
        "$VMUX_CLI_PATH" shell-report command >/dev/null 2>&1
        return 0
      }
      PROMPT_COMMAND="__vmux_prompt${PROMPT_COMMAND:+; $PROMPT_COMMAND}"
      trap '__vmux_debug' DEBUG
    fi

    # Claude goes through vmux's wrapper, which reports its state and opens its
    # subagents in panes.
    if [ -x "${VMUX_AGENT_SHIMS_DIR:-}/claude" ]; then
      claude() { "$VMUX_AGENT_SHIMS_DIR/claude" "$@"; }
    fi
    """#

    /// zsh functions that tell the app, over its socket, when the shell reaches a prompt or
    /// starts a command. They use zsh's own socket module, so nothing is forked, and they
    /// stay silent and leave `$?` alone when the app is not there.
    static let zshReporting = #"""
    zmodload zsh/net/socket 2>/dev/null

    # Escapes $1 for use inside a JSON string; result in REPLY.
    __vmux_json() {
      emulate -L zsh
      local s="$1"
      s="${s//\\/\\\\}"
      s="${s//\"/\\\"}"
      s="${s//$'\n'/\\n}"
      s="${s//$'\r'/\\r}"
      s="${s//$'\t'/\\t}"
      s="${s//[[:cntrl:]]/ }"
      REPLY="$s"
    }

    # __vmux_report <prompt|command> [exit-status]
    __vmux_report() {
      local __vmux_status=$?
      emulate -L zsh
      setopt local_traps local_options no_xtrace
      [[ -n "$VMUX_SOCKET_PATH" && -n "$VMUX_SURFACE_ID" ]] || return $__vmux_status
      (( $+builtins[zsocket] )) || return $__vmux_status
      local REPLY cwd tty fd
      __vmux_json "$PWD"; cwd="$REPLY"
      __vmux_json "${TTY:-}"; tty="$REPLY"
      trap '' PIPE
      zsocket "$VMUX_SOCKET_PATH" 2>/dev/null || return $__vmux_status
      fd=$REPLY
      print -r -u $fd -- "{\"id\":\"shell\",\"command\":\"shell_report\",\"params\":{\"surface_id\":\"$VMUX_SURFACE_ID\",\"event\":\"$1\",\"exit\":\"${2:-}\",\"cwd\":\"$cwd\",\"tty\":\"$tty\"}}" 2>/dev/null
      exec {fd}>&-
      return $__vmux_status
    }
    """#
}
