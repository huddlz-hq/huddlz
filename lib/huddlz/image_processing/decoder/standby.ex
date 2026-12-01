defmodule Huddlz.ImageProcessing.Decoder.Standby do
  @moduledoc false
  use GenServer

  alias Huddlz.ImageProcessing.Decoder

  # Linked to the upload pool. All peers it starts also stop when the pool exits.
  def start_link, do: GenServer.start_link(__MODULE__, nil)

  def take(standby) do
    decoder = GenServer.call(standby, :take, 30_000)
    Process.link(decoder.peer)
    decoder
  end

  @impl true
  def init(nil) do
    Process.flag(:trap_exit, true)
    {:ok, nil, {:continue, :warm}}
  end

  @impl true
  def handle_continue(:warm, nil), do: {:noreply, Decoder.start_link()}

  @impl true
  def handle_call(:take, _from, decoder), do: {:reply, decoder, nil, {:continue, :warm}}

  @impl true
  def handle_info({:EXIT, peer, _reason}, %Decoder{peer: peer}),
    do: {:noreply, nil, {:continue, :warm}}

  def handle_info({:EXIT, _retired_peer, _reason}, decoder), do: {:noreply, decoder}
end
