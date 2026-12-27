defmodule HttpArena.MixProject do
  use Mix.Project

  def project do
    [
      app: :httparena,
      version: "1.0.0",
      elixir: "~> 1.20",
      start_permanent: true,
      deps: deps()
    ]
  end

  def application do
    [
      extra_applications: [:logger, :ssl, :crypto, :public_key],
      mod: {HttpArena.Application, []}
    ]
  end

  defp deps do
    [
      {:muro_plug, "0.3.1"},
      {:plug, "~> 1.16"},
      {:jason, "~> 1.4"},
      {:websock, "~> 0.5"}
    ]
  end
end
