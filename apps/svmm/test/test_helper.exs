ekv_dir = Application.get_env(:svmm, :ekv_data_dir)

if ekv_dir do
  File.rm_rf!(ekv_dir)
end

unless Node.alive?() do
  # Distribution needs epmd, which Node.start/2 does not start; a developer machine has it.
  with epmd when is_binary(epmd) <- System.find_executable("epmd") do
    System.cmd(epmd, ["-daemon"])
  end

  case Node.start(:"test_node@127.0.0.1", name_domain: :longnames) do
    {:ok, _} -> :ok
    {:error, reason} -> raise "cannot start distributed Erlang for the tests: #{inspect(reason)}"
  end
end

ExUnit.start()
