import Foundation

extension ShellIntegrationScripts {
    /// `fish/vendor_conf.d/vmux.fish`, found by fish through XDG_DATA_DIRS. It reports
    /// prompts and command starts; the user's own configuration directory is left alone.
    static let fishConfig = #"""
    # vmux shell integration for fish. Injected automatically, do not source manually.

    if test -n "$VMUX_SURFACE_ID"; and test -n "$VMUX_SOCKET_PATH"; and test -x "$VMUX_CLI_PATH"
        set -g _VMUX_CMD_ACTIVE 0
        set -g _VMUX_CMD_START 0
        set -g _VMUX_CMD_TEXT ""
        set -g _VMUX_LAST_STATUS 0

        function _vmux_now
            if test -n "$EPOCHSECONDS"
                printf '%s\n' "$EPOCHSECONDS"
            else
                date +%s
            end
        end

        function _vmux_report --argument-names event exit_status
            "$VMUX_CLI_PATH" shell-report $event $exit_status >/dev/null 2>&1
        end

        # A TUI killed mid-run leaves its modes on: mouse reporting types reports
        # like 35;1;13M at the prompt. After the command and before fish's reader
        # turns bracketed paste back on.
        function _vmux_reset_terminal_leftover_modes --on-event fish_postexec
            set -g _VMUX_LAST_STATUS $status
            isatty stdout; or return 0
            printf '\033[?9l\033[?1000l\033[?1002l\033[?1003l\033[?1005l\033[?1006l\033[?1015l\033[?1016l\033[?1004l\033[?2004l\033[?25h'
        end

        function _vmux_preexec --on-event fish_preexec
            set -g _VMUX_CMD_ACTIVE 1
            set -g _VMUX_CMD_START (_vmux_now)
            set -g _VMUX_CMD_TEXT "$argv[1]"
            _vmux_report command
        end

        function _vmux_prompt --on-event fish_prompt
            _vmux_report prompt $_VMUX_LAST_STATUS
            if test "$_VMUX_CMD_ACTIVE" = 1
                set -g _VMUX_CMD_ACTIVE 0
                set -l elapsed (math (_vmux_now) - $_VMUX_CMD_START)
                set -l threshold 10
                test -n "$VMUX_NOTIFY_MIN_SECONDS"; and set threshold $VMUX_NOTIFY_MIN_SECONDS
                if test $elapsed -ge $threshold; and isatty stdout
                    set -l clean (string replace -ra '[[:cntrl:]]' ' ' -- "$_VMUX_CMD_TEXT" | string replace -a ';' ',' | string sub -l 72)
                    printf '\033]99;vmux-cmd;%d;%d;%s\007' $_VMUX_LAST_STATUS $elapsed "$clean"
                end
            end
        end
    end

    # Claude goes through vmux's wrapper, which reports its state and opens its
    # subagents in panes.
    if test -n "$VMUX_AGENT_SHIMS_DIR"; and test -x "$VMUX_AGENT_SHIMS_DIR/claude"
        function claude
            "$VMUX_AGENT_SHIMS_DIR/claude" $argv
        end
    end
    """#
}

// The code in this file was adapted from cmux: https://github.com/manaflow-ai/cmux
