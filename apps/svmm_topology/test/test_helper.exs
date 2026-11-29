# The topology layer does not start EKV itself; give it a private instance.
unless Node.alive?() do
  Node.start(:"topology_test@127.0.0.1", name_domain: :longnames)
end

dir = Path.join(System.tmp_dir!(), "svmm_topology_test_ekv")
File.rm_rf!(dir)

{:ok, _} = EKV.start_link(name: :topology_test, data_dir: dir, cluster_size: 1, shards: 2)

previous = Application.get_env(:svmm_topology, :ekv)
Application.put_env(:svmm_topology, :ekv, :topology_test)

# `mix test` in an umbrella shares one VM: do not leak into the other apps.
ExUnit.after_suite(fn _ ->
  if previous,
    do: Application.put_env(:svmm_topology, :ekv, previous),
    else: Application.delete_env(:svmm_topology, :ekv)
end)

ExUnit.start()
