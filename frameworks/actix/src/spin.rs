//! GET /spin/{us}: uneven-cost's costly request. The handler keeps its worker
//! busy for `us` microseconds of the monotonic clock, then answers the number.
//! It runs where every other handler runs and neither sleeps nor yields: the
//! profile measures where CPU-heavy requests land, so this one has to cost the
//! CPU it names.

use std::time::{Duration, Instant};

use actix_web::{web, HttpResponse};

/// The longest spin a request may ask for: one second.
const MAX_US: u64 = 1_000_000;

pub async fn spin(path: web::Path<u64>) -> HttpResponse {
    let us = path.into_inner();
    if us > MAX_US {
        return HttpResponse::BadRequest().finish();
    }
    let end = Instant::now() + Duration::from_micros(us);
    while Instant::now() < end {}
    HttpResponse::Ok()
        .content_type("text/plain")
        .body(us.to_string())
}
