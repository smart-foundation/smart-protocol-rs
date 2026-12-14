//! Refresh-rate conversion: the ONE owner of milli-Hz ↔ rational
//! (`T.FrameRate`) ↔ frame-interval arithmetic, shared by the
//! compositor (which publishes `OutputInfo.refreshRate` and paces
//! its frame callbacks) and the shell (which paces its commits
//! from the published rate). Pure arithmetic, `core`-only.

use core::time::Duration;

/// The named fallback rate (milli-Hz) used when a host reports no
/// mode: 60 Hz. Named, not a bare literal at call sites, because
/// it is an assumption (the common nested-host rate), not a fact —
/// a host that reports its real mode always overrides it.
pub const DEFAULT_REFRESH_MILLIHZ: i32 = 60_000;

fn gcd(mut a: u32, mut b: u32) -> u32 {
    while b != 0 {
        let t = b;
        b = a % b;
        a = t;
    }
    a
}

/// Milli-Hz → exact rational `(numerator, denominator)` in Hz,
/// reduced (60000 → 60/1; 59940 → 2997/50, i.e. exactly 59.94).
/// A non-positive rate is "no mode reported" and yields the named
/// default's rational.
pub fn frame_rate_from_millihz(millihz: i32) -> (u32, u32) {
    if millihz <= 0 {
        return (60, 1);
    }
    let num = millihz as u32;
    let den = 1000u32;
    let g = gcd(num, den);
    (num / g, den / g)
}

/// Rational Hz → frame interval, fractional part kept
/// (60/1 → 16.667 ms; 2997/50 → 16.683 ms; 144/1 → 6.944 ms).
/// A zero denominator or numerator yields the named default's
/// interval rather than a fabricated zero.
pub fn frame_interval(numerator: u32, denominator: u32) -> Duration {
    if numerator == 0 || denominator == 0 {
        return default_frame_interval();
    }
    // 1e9 ns * den / num, in u64 (den/num are small; no overflow:
    // worst case num=1, den=1000 → 1e12).
    let nanos = (1_000_000_000u64 * denominator as u64) / numerator as u64;
    Duration::from_nanos(nanos)
}

/// Milli-Hz → frame interval via the exact rational.
pub fn interval_from_millihz(millihz: i32) -> Duration {
    let (num, den) = frame_rate_from_millihz(millihz);
    frame_interval(num, den)
}

/// The named default's interval (60 Hz → 16.667 ms).
pub fn default_frame_interval() -> Duration {
    frame_interval(60, 1)
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn rational_reductions_are_exact() {
        assert_eq!(frame_rate_from_millihz(60_000), (60, 1));
        assert_eq!(frame_rate_from_millihz(59_940), (2997, 50));
        assert_eq!(frame_rate_from_millihz(144_000), (144, 1));
        assert_eq!(frame_rate_from_millihz(0), (60, 1), "no mode → named default");
        assert_eq!(frame_rate_from_millihz(-5), (60, 1));
    }

    #[test]
    fn intervals_keep_the_fraction() {
        // 60 Hz → 16.6667 ms
        assert_eq!(interval_from_millihz(60_000), Duration::from_nanos(16_666_666));
        // 59.94 Hz → 16.6834 ms (1e9 * 50 / 2997)
        assert_eq!(interval_from_millihz(59_940), Duration::from_nanos(16_683_350));
        // 144 Hz → 6.9444 ms
        assert_eq!(interval_from_millihz(144_000), Duration::from_nanos(6_944_444));
        assert_eq!(default_frame_interval(), Duration::from_nanos(16_666_666));
        assert_eq!(frame_interval(0, 0), default_frame_interval());
    }
}
