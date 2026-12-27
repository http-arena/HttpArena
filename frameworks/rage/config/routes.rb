Rage.routes.draw do
  get  '/delay/:ms',      to: 'benchmark#delay'
  get  '/baseline11',     to: 'benchmark#baseline_one'
  post '/baseline11',     to: 'benchmark#baseline_one'
  get  '/baseline2',      to: 'benchmark#baseline_two'
  get  '/json/:count',    to: 'benchmark#json_endpoint'
  get  '/async-db',       to: 'benchmark#async_db'
  post '/echo',           to: 'benchmark#echo_body'

  # Catch-all for unknown paths → 404
  get '*', to: 'benchmark#not_found'
end
