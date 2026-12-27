defmodule HttpArena.EchoWebSocket do
  @behaviour WebSock

  @impl true
  def init(state), do: {:ok, state}

  # One frame back, with the opcode and payload that arrived.
  @impl true
  def handle_in({data, opcode: opcode}, state) when opcode in [:text, :binary] do
    {:push, {opcode, data}, state}
  end

  @impl true
  def handle_info(_message, state), do: {:ok, state}
end
