defmodule Svmm.Agents.VmSpec do
  @moduledoc """
  The options for a new VM (what Cockpit's "Create VM" dialog asks for), checked
  and normalized before they go to an agent in a `:create_vm` command.

  The agent builds the libvirt XML from the spec and validates it again; this
  module exists so the UI and the API can show field errors without a round trip.

  A normalized spec is a map with atom keys:

      %{
        name: "web-1",
        memory_bytes: 2_147_483_648,
        vcpus: 2,
        os_variant: "",
        firmware: :bios | :uefi,
        disk: %{kind: :new_qcow2 | :new_raw | :existing | :none, size_bytes: 0, pool: "", path: ""},
        source: %{kind: :none | :iso | :pxe, path: ""},
        network: "",
        vnc: true,
        serial: true
      }

  Empty `pool` and `network` mean the host's `default`.
  """

  @min_memory 64 * 1024 * 1024
  @max_vcpus 1024
  @default_disk_size 10 * 1024 * 1024 * 1024

  @name ~r/^[A-Za-z0-9][A-Za-z0-9._-]{0,63}$/
  @os ~r/^[A-Za-z0-9][A-Za-z0-9._+-]{0,63}$/

  @type t :: %{
          name: String.t(),
          memory_bytes: pos_integer(),
          vcpus: pos_integer(),
          os_variant: String.t(),
          firmware: :bios | :uefi,
          disk: map(),
          source: map(),
          network: String.t(),
          vnc: boolean(),
          serial: boolean()
        }

  @doc "The smallest memory the agent accepts, in bytes."
  @spec min_memory() :: pos_integer()
  def min_memory, do: @min_memory

  @doc "Size of a new disk when none is given, in bytes."
  @spec default_disk_size() :: pos_integer()
  def default_disk_size, do: @default_disk_size

  @doc """
  Validates `params` (atom or string keys; numbers may be strings, as from a form)
  and returns the normalized spec, or a map of field => message.

  Field keys are `:name`, `:memory_bytes`, `:vcpus`, `:os_variant`, `:disk`,
  `:disk_size`, `:disk_path`, `:pool`, `:source_path`, `:network` and `:base`
  (the combination does not boot).
  """
  @spec normalize(map()) :: {:ok, t()} | {:error, %{atom() => String.t()}}
  def normalize(params) when is_map(params) do
    params = atomize(params)
    disk_kind = enum(params[:disk_kind], [:new_qcow2, :new_raw, :existing, :none], :new_qcow2)
    source_kind = enum(params[:source_kind], [:none, :iso, :pxe], :none)

    spec = %{
      name: text(params[:name]),
      memory_bytes: integer(params[:memory_bytes]),
      vcpus: integer(params[:vcpus]),
      os_variant: text(params[:os_variant]),
      firmware: enum(params[:firmware], [:bios, :uefi], :bios),
      disk: %{
        kind: disk_kind,
        size_bytes: integer(params[:disk_size_bytes]),
        pool: text(params[:pool]),
        path: text(params[:disk_path])
      },
      source: %{kind: source_kind, path: text(params[:source_path])},
      network: text(params[:network]),
      vnc: bool(params[:vnc], true),
      serial: bool(params[:serial], true)
    }

    spec = default_disk_size(spec)

    case errors(spec) do
      errors when map_size(errors) == 0 -> {:ok, spec}
      errors -> {:error, errors}
    end
  end

  @doc "True when `spec` is already a valid normalized spec."
  @spec valid?(term()) :: boolean()
  def valid?(%{disk: %{}, source: %{}} = spec), do: errors(spec) == %{}
  def valid?(_), do: false

  defp default_disk_size(%{disk: %{kind: kind, size_bytes: 0} = disk} = spec)
       when kind in [:new_qcow2, :new_raw],
       do: %{spec | disk: %{disk | size_bytes: @default_disk_size}}

  defp default_disk_size(spec), do: spec

  defp errors(spec) do
    %{}
    |> check(:name, spec.name =~ @name, "use letters, digits, '.', '_' or '-' (at most 64)")
    |> check(
      :memory_bytes,
      is_integer(spec.memory_bytes) and spec.memory_bytes >= @min_memory,
      "at least 64 MiB"
    )
    |> check(
      :vcpus,
      is_integer(spec.vcpus) and spec.vcpus in 1..@max_vcpus,
      "between 1 and #{@max_vcpus}"
    )
    |> check(:os_variant, spec.os_variant == "" or spec.os_variant =~ @os, "not a valid OS id")
    |> check(:network, spec.network == "" or spec.network =~ @name, "not a valid network name")
    |> disk_errors(spec.disk)
    |> source_errors(spec.source)
    |> boot_errors(spec)
  end

  defp disk_errors(errors, %{kind: kind} = disk) when kind in [:new_qcow2, :new_raw] do
    errors
    |> check(:disk_size, is_integer(disk.size_bytes) and disk.size_bytes > 0, "must be positive")
    |> check(:pool, disk.pool == "" or disk.pool =~ @name, "not a valid pool name")
  end

  defp disk_errors(errors, %{kind: :existing, path: path}),
    do: check(errors, :disk_path, absolute?(path), "an absolute path is required")

  defp disk_errors(errors, _none), do: errors

  defp source_errors(errors, %{kind: :iso, path: path}),
    do: check(errors, :source_path, absolute?(path), "an absolute path to the ISO is required")

  defp source_errors(errors, _source), do: errors

  # Something has to boot: a disk, an ISO or the network.
  defp boot_errors(errors, %{disk: %{kind: :none}, source: %{kind: :none}}),
    do: Map.put(errors, :base, "Nothing to boot from: add a disk, an ISO or choose network boot.")

  defp boot_errors(errors, _spec), do: errors

  defp check(errors, _field, true, _message), do: errors
  defp check(errors, field, _false, message), do: Map.put_new(errors, field, message)

  defp absolute?(path),
    do:
      is_binary(path) and String.starts_with?(path, "/") and
        not Enum.member?(Path.split(path), "..") and not String.contains?(path, <<0>>)

  @fields ~w(name memory_bytes vcpus os_variant firmware disk_kind disk_size_bytes pool
             disk_path source_kind source_path network vnc serial)a

  # Keeps the known fields, given as atoms or strings; anything else is ignored.
  defp atomize(params) do
    for field <- @fields, into: %{} do
      {field, Map.get(params, field, Map.get(params, Atom.to_string(field)))}
    end
  end

  defp text(v) when is_binary(v), do: String.trim(v)
  defp text(_), do: ""

  defp integer(v) when is_integer(v), do: v

  defp integer(v) when is_binary(v) do
    case Integer.parse(String.trim(v)) do
      {n, ""} -> n
      _ -> 0
    end
  end

  defp integer(_), do: 0

  defp bool(v, _default) when is_boolean(v), do: v
  defp bool(v, _default) when v in ["true", "on"], do: true
  defp bool(v, _default) when v in ["false", "off"], do: false
  defp bool(_v, default), do: default

  defp enum(v, allowed, default) when is_binary(v) do
    Enum.find(allowed, default, &(Atom.to_string(&1) == v))
  end

  defp enum(v, allowed, default), do: if(v in allowed, do: v, else: default)
end
