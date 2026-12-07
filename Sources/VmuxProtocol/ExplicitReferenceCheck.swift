import Foundation

/// Decides whether a request names a target that does not exist.
///
/// A request can carry two kinds of target. `workspace`, `pane` and `surface` are what the
/// caller typed. `workspace_id`, `pane_id` and `surface_id` are filled in from the calling
/// pane's environment and can be out of date after a tab is moved, so they stay advisory.
/// Only the typed kind is checked: a typo must fail instead of acting on whatever is focused.
public enum ExplicitReferenceCheck {
    /// Set by callers (the tmux shim) that rely on the older fall-back-to-focused behaviour.
    public static let lenientKey = "lenient_refs"

    public static func firstUnresolved(
        in params: [String: String],
        workspaceExists: (String) -> Bool,
        paneExists: (String) -> Bool,
        surfaceExists: (String) -> Bool
    ) -> String? {
        if params[lenientKey] == "true" {
            return nil
        }
        if let raw = params["workspace"], !raw.isEmpty, !workspaceExists(raw) {
            return "Workspace not found: \(raw)"
        }
        if let raw = params["pane"], !raw.isEmpty, !paneExists(raw) {
            return "Pane not found: \(raw)"
        }
        if let raw = params["surface"], !raw.isEmpty, !surfaceExists(raw) {
            return "Surface not found: \(raw)"
        }
        return nil
    }
}
