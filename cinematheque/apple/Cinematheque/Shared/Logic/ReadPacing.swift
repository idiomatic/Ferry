/// When the catalog may be read back again as changes stream in from
/// elsewhere (a link's, a sync's, a crawl's): a read starts no sooner after
/// the last ended than `ratio` times as long as that one took, so reading
/// the whole catalog back takes at most a fifth of a core however fast the
/// changes come, and what arrives meanwhile is read in one pass. This
/// device's own changes are read at once, not paced. Tested apart
/// (CinemathequeTests).
struct ReadPacing {
    static let ratio = 4
    private var next: ContinuousClock.Instant?

    /// Whether a read of others' changes may start `now`.
    func due(_ now: ContinuousClock.Instant) -> Bool { next.map { now >= $0 } ?? true }

    /// Notes a read that ran from `began` to `ended`.
    mutating func read(began: ContinuousClock.Instant, ended: ContinuousClock.Instant) {
        next = ended + (ended - began) * Self.ratio
    }
}
