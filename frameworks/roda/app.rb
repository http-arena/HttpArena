# frozen_string_literal: true

require 'bundler/setup'
Bundler.require(:default)

require 'zlib'

Symbol.alias_method(:to_s, :name)

class Hash
  def symbolize_keys!
    transform_keys! { |key| key.to_sym }
  end
end

class App < Roda
  DATA_DIR = ENV.fetch('DATA_DIR', '/data')
  # Load dataset
  dataset_path = File.join DATA_DIR, 'dataset.json'
  if File.exist?(dataset_path)
    items = JSON.parse(File.read(dataset_path)).map do |item|
      item.symbolize_keys!
      item[:rating].symbolize_keys!
      item
    end
    opts[:dataset_items] = items
  end

  CRUD_COLUMNS = 'id, name, category, price, quantity, active, tags, rating_score, rating_count'
  SELECT_QUERY = "SELECT #{CRUD_COLUMNS} FROM items WHERE price BETWEEN $1 AND $2 LIMIT $3".freeze

  plugin :public, root: File.join(DATA_DIR, 'static'), gzip: true, brotli: true
  plugin :request_headers
  plugin :plain_hash_response_headers
  plugin :halt
  plugin :send_file
  plugin :all_verbs

  route do |r|
    r.root { 'ok' }

    r.is 'pipeline' do
      render_plain 'ok'
    end

    # Rack serves this on a worker, so the wait holds one - which is what the profile measures
    # for a synchronous stack.
    r.is 'delay', String do |ms|
      ms = ms.to_i
      sleep(ms / 1000.0) if ms > 0
      render_plain ms.to_s
    end

    r.is('baseline11') do
      params = request.GET
      total = params['a'].to_i + params['b'].to_i
      if request.post?
        total += request.body.read.to_i
      end
      render_plain total.to_s
    end

    r.is 'baseline2' do
      params = request.GET
      total = params['a'].to_i + params['b'].to_i
      render_plain total.to_s
    end

    r.is 'json', Integer do |count|
      params = request.GET
      dataset = opts[:dataset_items]
      r.halt 500, 'No dataset' unless dataset
      m = (params['m'] || 1).to_i
      items = dataset.slice(0, count).map do |d|
        d.merge(total: (d[:price] * d[:quantity] * m))
      end

      render_json JSON.generate(items: items, count: count)
    end

    r.is 'echo' do
      response[RodaResponseHeaders::CONTENT_TYPE] = 'application/octet-stream'
      request.body&.read.to_s
    end

    r.is 'async-db' do
      params = request.GET
      min_val = (params['min'] || 10).to_i
      max_val = (params['max'] || 50).to_i
      limit = (params['limit'] || 50).to_i.clamp(1, 50)

      rows = self.class.get_async_db&.with do |connection|
        connection.exec_prepared('select', [min_val, max_val, limit])
      end || []

      items = rows.map do |row|
        map_row(row)
      end
      render_json JSON.generate({ items: items, count: items.length })
    end

    r.on('static') { r.public }
  end

  private

  def render_json(json)
    response[RodaResponseHeaders::CONTENT_TYPE] = 'application/json'
    json
  end

  def render_plain(plain)
    response[RodaResponseHeaders::CONTENT_TYPE] = 'text/plain'
    plain
  end

  def map_row(row)
    mapped_row = {
      id: row['id'],
      name: row['name'],
      category: row['category'],
      price: row['price'],
      quantity: row['quantity'],
      active: row['active'] == 1,
    }
    mapped_row[:tags] = JSON.parse(row['tags']) if row['tags']
    mapped_row[:rating] = { score: row['rating_score'], count: row['rating_count'] } if row['rating_score'] && row['rating_count']
    mapped_row
  end

  def self.get_async_db
    @async_db ||= begin
      return unless ENV['DATABASE_URL']
      ConnectionPool.new(size: pool_size, timeout: 5) do
        db = PG.connect(ENV['DATABASE_URL'])
        db.prepare('select', SELECT_QUERY)
        db
      end
    end
  end

  def self.redis
    @redis ||= begin
      return unless ENV['REDIS_URL']
      ConnectionPool::Wrapper.new(size: pool_size, timeout: 10) do
        Redis.new(url: ENV['REDIS_URL'])
      end
    end
  end

  def self.pool_size
    ENV.fetch('THREADS', 1).to_i
  end
end
