public struct ScrollCalendarVideoPlaybackConfiguration: Equatable {
    public let maxSimultaneousMemoryVideos: Int
    public let maxSimultaneousCalendarVideos: Int

    public init(
        maxSimultaneousMemoryVideos: Int = 4,
        maxSimultaneousCalendarVideos: Int = 2
    ) {
        self.maxSimultaneousMemoryVideos = max(0, maxSimultaneousMemoryVideos)
        self.maxSimultaneousCalendarVideos = max(0, maxSimultaneousCalendarVideos)
    }
}
