# Ubuntu rather than Alpine: ioxide ships its native libraries for glibc only
FROM mcr.microsoft.com/dotnet/sdk:11.0-resolute-aot AS build
WORKDIR /src

COPY genhttp.csproj ./
RUN dotnet restore -r linux-x64

COPY . .
RUN dotnet publish genhttp.csproj -c Release -r linux-x64 --no-restore -o /app

FROM mcr.microsoft.com/dotnet/runtime-deps:11.0-resolute
WORKDIR /app
COPY --from=build /app .

# 8080 h1, 8081 h1+TLS, 8082 h2c, 8443 h2 over TCP and h3 over QUIC (UDP)
EXPOSE 8080 8081 8082 8443 8443/udp
ENTRYPOINT ["./genhttp"]
