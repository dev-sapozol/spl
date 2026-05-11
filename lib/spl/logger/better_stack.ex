defmodule Spl.Logger.BetterStack do
  @behaviour :gen_event

  defstruct [
    :level,
    :buffer,
    buffer_size: 0,
    max_buffer_size: 50
  ]

  @endpoint "https://in.logs.betterstack.com"

  @impl true
  def init(__MODULE__) do
    config = Application.get_env(:spl, __MODULE__, [])

    state = %__MODULE__{
      level: Keyword.get(config, :level, :info),
      buffer: []
    }

    {:ok, state}
  end

  @impl true
  def handle_event(:flush, state) do
    flush_buffer(state)
    {:ok, %{state | buffer: [], buffer_size: 0}}
  end

  def handle_event({level, _gl, {Logger, message, timestamp, metadata}}, state) do
    if Logger.compare_levels(level, state.level) != :lt do
      entry = format_entry(level, message, timestamp, metadata)
      new_buffer = [entry | state.buffer]
      new_size = state.buffer_size + 1

      if new_size >= state.max_buffer_size do
        flush_logs(new_buffer)
        {:ok, %{state | buffer: [], buffer_size: 0}}
      else
        {:ok, %{state | buffer: new_buffer, buffer_size: new_size}}
      end
    else
      {:ok, state}
    end
  end

  def handle_event(_, state), do: {:ok, state}

  @impl true
  def handle_call({:configure, options}, state) do
    new_state = %{state | level: Keyword.get(options, :level, state.level)}
    {:ok, :ok, new_state}
  end


  defp flush_buffer(%{buffer: []}), do: :ok
  defp flush_buffer(%{buffer: buffer}), do: flush_logs(buffer)

  defp flush_logs([]), do: :ok
  defp flush_logs(logs) do
    token = Application.get_env(:spl, __MODULE__, [])
             |> Keyword.get(:source_token)
             |> then(&(&1 || System.get_env("BETTERSTACK_SOURCE_TOKEN")))

    if is_nil(token) do
      IO.puts("[BetterStack] source_token no configurado, saltando flush")
    else
      payload = Jason.encode!(logs)

      case Req.post(@endpoint,
        body: payload,
        headers: [
          {"Authorization", "Bearer #{token}"},
          {"Content-Type", "application/json"}
        ]
      ) do
        {:ok, %{status: 202}} ->
          :ok

        {:ok, %{status: 401}} ->
          IO.puts("[BetterStack] Token inválido (401). Verifica BETTERSTACK_SOURCE_TOKEN.")

        {:ok, %{status: status, body: body}} ->
          IO.puts("[BetterStack] Respuesta inesperada #{status}: #{inspect(body)}")

        {:error, reason} ->
          IO.puts("[BetterStack] Error de conexión: #{inspect(reason)}")
      end
    end
  end

  defp format_entry(level, message, {date, {h, m, s, ms}}, metadata) do
    {{year, month, day}, _} = {date, nil}

    %{
      dt: "#{year}-#{pad(month)}-#{pad(day)}T#{pad(h)}:#{pad(m)}:#{pad(s)}.#{ms}Z",
      level: to_string(level),
      message: IO.iodata_to_binary(message),
      module: metadata[:module],
      function: metadata[:function],
      line: metadata[:line],
      request_id: metadata[:request_id]
    }
    |> Map.filter(fn {_k, v} -> not is_nil(v) end)
  end

  defp pad(n) when n < 10, do: "0#{n}"
  defp pad(n), do: "#{n}"
end
