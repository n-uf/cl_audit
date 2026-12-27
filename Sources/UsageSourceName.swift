// UsageSourceName: how the app names where numbers came from (`Usage.source`), for the reader (Reader.swift) and the shared readings
// (SharedReadings.swift) alike. (`UsageSource` itself is the exchange's type, AgentUsageExchange.)

enum UsageSourceName {
    /// How the usage endpoint's numbers name their source.
    static let endpoint = "Anthropic"
    /// How the numbers Claude Code gave (the second channel, when the direct read failed) name their source: what the
    /// refresh button's tip shows ("numbers from Claude Code").
    static let claude = "Claude Code"
}
