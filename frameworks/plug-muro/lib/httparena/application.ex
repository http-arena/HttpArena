defmodule HttpArena.Application do
  use Application

  @cert "/certs/server.crt"
  @key "/certs/server.key"

  @impl true
  def start(_type, _args) do
    dataset =
      case File.read(System.get_env("DATASET_PATH") || "/data/dataset.json") do
        {:ok, body} -> Jason.decode!(body)
        _ -> []
      end

    :persistent_term.put(:dataset, dataset)

    data_dir = System.get_env("DATA_DIR") || "/data"

    :persistent_term.put(
      :httparena_static,
      Plug.Static.init(
        at: "/static",
        from: Path.join(data_dir, "static"),
        gzip: true,
        brotli: true
      )
    )

    children =
      [
        listener(:http, 8080, []),
        listener(:http, 8082, [])
      ] ++ tls_listeners()

    Supervisor.start_link(children, strategy: :one_for_one, name: HttpArena.Supervisor)
  end

  # 8080 is HTTP/1.1 (and h2c prior knowledge, which MuroPlug serves on the
  # same plain port). 8082 is the cleartext h2c listener. WebSockets stay on
  # HTTP/1.1, so they are served from 8080.
  defp listener(scheme, port, extra) do
    opts =
      [
        plug: HttpArena.Router,
        scheme: scheme,
        port: port,
        ip: {0, 0, 0, 0},
        compress: true,
        # Per acceptor. The default 16384, times 100 acceptors, can hold the
        # fleet only when accepts spread out. :infinity removes that cap.
        # It does not preallocate a connection table.
        thousand_island_options: [num_connections: :infinity],
        id: {scheme, port}
      ] ++ extra

    {MuroPlug, opts}
  end

  # 8081 is HTTP/1.1 over TLS. 8443 is HTTPS with HTTP/2 through ALPN.
  # MuroPlug advertises h2 and http/1.1 on TLS by default. The harness mounts
  # /certs only for the TLS profiles, so without them only the plain ports
  # come up.
  defp tls_listeners do
    if File.exists?(@cert) and File.exists?(@key) do
      tls = [certfile: @cert, keyfile: @key]
      [listener(:https, 8081, tls), listener(:https, 8443, tls)]
    else
      []
    end
  end
end
