defmodule HttpArena.Router do
  use Plug.Router

  plug(:static)
  # Ahead of dispatch. Plug.Router wraps an exception from a route in
  # Plug.Conn.WrapperError, and MuroPlug 0.3.1 answers a refused handshake
  # only when it sees the bare UpgradeError. From this plug the adapter
  # writes 400, or 426 when the version is not 13.
  plug(:websocket)
  plug(:match)
  plug(:dispatch)

  get "/pipeline" do
    send_text(conn, "ok")
  end

  # Process.sleep suspends this request's process, not a scheduler thread: the BEAM runs each
  # request in its own process, so the waits in flight are bounded by memory.
  get "/delay/:ms" do
    case Integer.parse(ms) do
      {value, ""} when value >= 0 ->
        if value > 0, do: Process.sleep(value)
        send_text(conn, Integer.to_string(value))

      _ ->
        send_resp(conn, 404, "")
    end
  end

  match "/baseline11", via: [:get, :post] do
    {conn, sum} = baseline_sum(conn)
    send_text(conn, Integer.to_string(sum))
  end

  get "/baseline2" do
    {conn, sum} = baseline_sum(conn)
    send_text(conn, Integer.to_string(sum))
  end

  get "/json/:count" do
    conn = fetch_query_params(conn)
    dataset = :persistent_term.get(:dataset, [])
    count = count |> to_int() |> max(0) |> min(length(dataset))

    m =
      case conn.query_params["m"] do
        nil -> 1
        value -> to_int(value)
      end

    items =
      dataset
      |> Enum.take(count)
      |> Enum.map(fn item ->
        Map.put(item, "total", item["price"] * item["quantity"] * m)
      end)

    conn
    |> put_resp_content_type("application/json")
    |> send_resp(200, Jason.encode!(%{items: items, count: count}))
  end

  post "/echo" do
    {body, conn} = read_body_all(conn, [])

    conn
    |> put_resp_content_type("application/octet-stream", nil)
    |> send_resp(200, body)
  end

  # POST /json?k=<k>: parse the document, reorder every array, write it back.
  post "/json" do
    conn = fetch_query_params(conn)

    case non_neg_int(conn.query_params["k"] || "0") do
      {:ok, k} ->
        {body, conn} = read_body_all(conn, [])

        case Jason.decode(body) do
          {:ok, doc} ->
            conn
            |> put_resp_content_type("application/json")
            |> send_resp(200, Jason.encode!(reorder(doc, k)))

          {:error, _} ->
            send_resp(conn, 400, "")
        end

      :error ->
        send_resp(conn, 400, "")
    end
  end

  match _ do
    send_resp(conn, 404, "")
  end

  defp websocket(%Plug.Conn{method: "GET", request_path: "/ws"} = conn, _opts) do
    conn
    |> upgrade_adapter(:websocket, {HttpArena.EchoWebSocket, nil, []})
    |> halt()
  end

  defp websocket(conn, _opts), do: conn

  # Plug.Static, initialized once at startup. A missing file falls through.
  # A path that climbs out of the static root raises; answer 400.
  defp static(conn, _opts) do
    Plug.Static.call(conn, :persistent_term.get(:httparena_static))
  rescue
    e in Plug.Static.InvalidPathError ->
      conn
      |> send_resp(e.plug_status, "")
      |> halt()
  end

  defp baseline_sum(conn) do
    conn = fetch_query_params(conn)

    sum =
      conn.query_params
      |> Map.values()
      |> Enum.reduce(0, fn value, acc -> acc + to_int(value) end)

    if conn.method == "POST" do
      {body, conn} = read_body_all(conn, [])
      {conn, sum + to_int(body)}
    else
      {conn, sum}
    end
  end

  # Collects the body a chunk at a time. read_body/2 decodes chunked framing,
  # so a chunked request (which has no content-length) is read in full.
  defp read_body_all(conn, acc) do
    case read_body(conn, length: 8_000_000, read_length: 1_000_000) do
      {:ok, chunk, conn} -> {IO.iodata_to_binary(Enum.reverse([chunk | acc])), conn}
      {:more, chunk, conn} -> read_body_all(conn, [chunk | acc])
      {:error, _reason} -> {IO.iodata_to_binary(Enum.reverse(acc)), conn}
    end
  end

  # Reverse every array, then rotate it right by k mod length. Shorter arrays
  # stay as they are. Objects keep their members.
  defp reorder(list, k) when is_list(list) do
    items = Enum.map(list, &reorder(&1, k))
    n = length(items)

    if n < 2 do
      items
    else
      reversed = Enum.reverse(items)
      r = rem(k, n)

      if r == 0 do
        reversed
      else
        {head, tail} = Enum.split(reversed, n - r)
        tail ++ head
      end
    end
  end

  defp reorder(%{} = map, k) do
    Map.new(map, fn {key, value} -> {key, reorder(value, k)} end)
  end

  defp reorder(other, _k), do: other

  defp send_text(conn, body) do
    conn
    |> put_resp_content_type("text/plain")
    |> send_resp(200, body)
  end

  defp to_int(value) when is_binary(value) do
    case value |> String.trim() |> Integer.parse() do
      {number, _rest} -> number
      :error -> 0
    end
  end

  defp to_int(value) when is_integer(value), do: value
  defp to_int(_value), do: 0

  defp non_neg_int(value) when is_binary(value) do
    case Integer.parse(value) do
      {number, ""} when number >= 0 -> {:ok, number}
      _ -> :error
    end
  end

  defp non_neg_int(_value), do: :error
end
