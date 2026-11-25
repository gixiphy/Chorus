import Observation
import SwiftUI

/// Collects tokens emitted from formal view bodies during rendering.
/// Effect tests assert on these so skipping a branch or hard-coding a ForEach fails.
@MainActor
@Observable
final class ChorusRenderProbeSink {
    private(set) var tokens: [String] = []

    func reset() {
        tokens = []
    }

    func emit(_ token: String) {
        // Keep the latest value for a given prefix (e.g. footer interval text).
        if let sep = token.firstIndex(of: ":") {
            let prefix = token[..<sep]
            // Match "prefix:" exactly so F1 does not wipe F10/F11/F12.
            tokens.removeAll { $0.hasPrefix(String(prefix) + ":") }
        }
        if !tokens.contains(token) {
            tokens.append(token)
        }
    }
}

private enum ChorusRenderProbeSinkKey: EnvironmentKey {
    static let defaultValue: ChorusRenderProbeSink? = nil
}

extension EnvironmentValues {
    var chorusRenderProbeSink: ChorusRenderProbeSink? {
        get { self[ChorusRenderProbeSinkKey.self] }
        set { self[ChorusRenderProbeSinkKey.self] = newValue }
    }
}

private struct ChorusRenderProbeEmitter: ViewModifier {
    @Environment(\.chorusRenderProbeSink) private var sink
    var token: String

    func body(content: Content) -> some View {
        content
            .onAppear { sink?.emit(token) }
            .onChange(of: token) { _, newValue in
                sink?.emit(newValue)
            }
    }
}

/// Emits a token that includes this view's own `isEnabled` (after `.disabled`).
/// Building `disabled=` from settings alone does not count — removing `.disabled`
/// flips Environment isEnabled and must change the token.
private struct ChorusEnabledStateProbeEmitter: ViewModifier {
    @Environment(\.chorusRenderProbeSink) private var sink
    @Environment(\.isEnabled) private var isEnabled
    var tokenPrefix: String

    private var token: String {
        "\(tokenPrefix):disabled=\(!isEnabled)"
    }

    func body(content: Content) -> some View {
        content
            .onAppear { sink?.emit(token) }
            .onChange(of: token) { _, newValue in
                sink?.emit(newValue)
            }
    }
}

extension View {
    /// Marks a rendered control/row. Skipping the branch or removing the view
    /// drops the token from the environment sink.
    func chorusRenderProbe(_ token: String) -> some View {
        modifier(ChorusRenderProbeEmitter(token: token))
    }

    /// Probe that reads this control's own disabled state via `Environment.isEnabled`.
    /// Apply after `.disabled(...)` so the token tracks the formal control, not settings.
    func chorusEnabledStateProbe(_ tokenPrefix: String) -> some View {
        modifier(ChorusEnabledStateProbeEmitter(tokenPrefix: tokenPrefix))
    }
}

/// Injects a probe sink around a formal view for effect tests.
struct ChorusRenderProbeHost<Content: View>: View {
    var sink: ChorusRenderProbeSink
    var content: Content

    var body: some View {
        content
            .environment(\.chorusRenderProbeSink, sink)
    }
}
