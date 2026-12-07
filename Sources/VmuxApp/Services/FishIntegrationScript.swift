import Foundation

extension ShellIntegrationScripts {
    /// `fish/vendor_conf.d/vmux.fish`, found by fish through XDG_DATA_DIRS. It reports
    /// prompts and command starts; the user's own configuration directory is left alone.
    static let fishConfig = #"""
    # vmux shell integration for fish. Loaded automatically in vmux panes.

    if test -n "$VMUX_SURFACE_ID"; and test -n "$VMUX_SOCKET_PATH"; and test -x "$VMUX_CLI_PATH"
        set -g __vmux_ran_command 0
        set -g __vmux_last_status 0
        set -g __vmux_last_command ""

        # A command is about to run.
        function __vmux_on_preexec --on-event fish_preexec
            set -g __vmux_ran_command 1
            set -g __vmux_last_command "$argv[1]"
            "$VMUX_CLI_PATH" shell-report command >/dev/null 2>&1
        end

        # It finished; keep its exit status for the prompt report.
        function __vmux_on_postexec --on-event fish_postexec
            set -g __vmux_last_status $status
        end

        # Back at the prompt. fish times each command itself (CMD_DURATION, in
        # milliseconds), which is what decides whether a "finished" notice is sent.
        function __vmux_on_prompt --on-event fish_prompt
            "$VMUX_CLI_PATH" shell-report prompt $__vmux_last_status >/dev/null 2>&1
            test "$__vmux_ran_command" = 1; or return
            set -g __vmux_ran_command 0
            set -l seconds (math --scale=0 "$CMD_DURATION / 1000")
            set -l minimum 10
            test -n "$VMUX_NOTIFY_MIN_SECONDS"; and set minimum $VMUX_NOTIFY_MIN_SECONDS
            if test $seconds -ge $minimum; and isatty stdout
                set -l label (string replace -ra '[[:cntrl:]]' ' ' -- "$__vmux_last_command" | string replace -a ';' ',' | string sub -l 72)
                printf '\033]99;vmux-cmd;%d;%d;%s\007' $__vmux_last_status $seconds "$label"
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
