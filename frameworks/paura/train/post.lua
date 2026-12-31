-- POST /json?k= with the bodies of data.py, each time with another k.
local f = io.open(os.getenv("BODIES")); local reqs, n = {}, 0
while true do
  local len = f:read(9); if not len or #len < 9 then break end
  n = n + 1; reqs[n] = f:read(tonumber(len))
end
f:close()
local i, k, seed = 0, 0, 0
setup = function(thread) seed = seed + 1; thread:set("i0", seed * 97) end
init = function() i = i0; k = i0 * 7919 end
request = function()
  i = i + 1; k = (k * 48271 + 11) % 900000000
  return "POST /json?k=" .. (100000000 + k % 899999999) .. " HTTP/1.1\r\nHost: localhost:8080\r\nContent-Type: application/json\r\n" .. reqs[i % n + 1]
end
