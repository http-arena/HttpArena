require_relative 'app'

use Rack::Static, urls: ["/static/"], root: ENV.fetch("DATA_DIR", "/data"), gzip: true
use Rack::Deflater
run App
