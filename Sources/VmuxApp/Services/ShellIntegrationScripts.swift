import Foundation

enum ShellIntegrationScripts {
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
