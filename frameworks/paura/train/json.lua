-- Rotation of the json-comp and json-tls profiles; GZ=1 asks for compression.
local gz = os.getenv("GZ") == "1" and "Accept-Encoding: gzip, br\r\n" or ""
local reqs = {}
for i, p in ipairs({ "25?m=4", "40?m=8", "50?m=6" }) do
  reqs[i] = "GET /json/" .. p .. " HTTP/1.1\r\nHost: localhost:8080\r\n" .. gz .. "\r\n"
end
local i = 0
request = function() i = i % 3 + 1; return reqs[i] end
