//! GET /spin/{us}: uneven-cost's costly request. The handler keeps the runtime
//! worker it runs on busy for `us` microseconds of the monotonic clock, then
//! answers the number. It runs where every other handler runs and neither
//! sleeps nor yields: the profile measures where CPU-heavy requests land, so
//! this one has to cost the CPU it names.

use std::time::{Duration, Instant};

use axum::{extract::Path, http::StatusCode};

/// The longest spin a request may ask for: one second.
const MAX_US: u64 = 1_000_000;

pub async fn spin(Path(us): Path<u64>) -> Result<String, StatusCode> {
    if us > MAX_US {
        return Err(StatusCode::BAD_REQUEST);
    }
    let end = Instant::now() + Duration::from_micros(us);
    while Instant::now() < end {}
    Ok(us.to_string())
}
