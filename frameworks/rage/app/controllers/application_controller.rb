class ApplicationController < RageController::API

  CRUD_COLUMNS = 'id, name, category, price, quantity, active, tags, rating_score, rating_count'
  SELECT_QUERY = "SELECT #{CRUD_COLUMNS} FROM items WHERE price BETWEEN $1 AND $2 LIMIT $3"

  private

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
    processors = Integer(::Concurrent.available_processor_count)
    ENV.fetch('DATABASE_MAX_CONN', 256).to_i / processors
  end
end
