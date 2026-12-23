Rails.application.routes.draw do
  get  '/baseline11',  to: 'benchmark#baseline11'
  post '/baseline11',  to: 'benchmark#baseline11'
  post '/echo',        to: 'benchmark#echo_body'
  get  '/baseline2',   to: 'benchmark#baseline2'
  get  '/delay/:ms',   to: 'benchmark#delay'
  get  '/json/:count', to: 'benchmark#json_endpoint'
  get  '/async-db',    to: 'benchmark#async_db'

  # Catch-all for unknown paths → 404
  match '*path', to: 'benchmark#not_found', via: :all
end
