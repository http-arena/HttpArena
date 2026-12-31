-- The three requests of the baseline profile.
local h = "Host: localhost:8080\r\n"
local reqs = {
  "GET /baseline11?a=13&b=42 HTTP/1.1\r\n" .. h .. "\r\n",
  "POST /baseline11?a=13&b=42 HTTP/1.1\r\n" .. h .. "Content-Type: text/plain\r\nContent-Length: 2\r\n\r\n20",
  "POST /baseline11?a=13&b=42 HTTP/1.1\r\n" .. h .. "Content-Type: text/plain\r\nTransfer-Encoding: chunked\r\n\r\n2\r\n20\r\n0\r\n\r\n",
}
local i = 0
request = function() i = i % 3 + 1; return reqs[i] end
