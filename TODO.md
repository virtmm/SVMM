# SVMM Roadmap & Contributor Backlog

## 1. Agent & Hypervisor Layer (`svmm-agent`)

- [ ] Real libvirt `Hypervisor` for `svmm-agent` using pure-Go RPC (`digitalocean/go-libvirt` + `libvirtxml`)
- [ ] Step 2: `svmm-agent` reports `registration`, `vm`, and `vm_sync_complete` from libvirt (today only `svmm-fake-agent` sends them)
- [ ] Collect live VM CPU and memory usage from libvirt domain statistics
- [ ] Agent reconnect resilience (exponential backoff & reconnect handshake)

## 2. VM Lifecycle & Control Plane

- [x] Command protocol: `ping`, `start_vm`, `stop_vm`, `full_refresh` with tracked results (`Svmm.Agents.command/3`)
- [ ] Start/stop buttons on the VM page, showing pending/failed results (subscribe to `Svmm.Agents.Commands.topic/0`)
- [ ] `define_vm` / `delete_vm` commands (server dispatch + agent execution)
- [ ] Extended VM commands: `reboot_vm`, `pause_vm`, `resume_vm`

## 3. Inventory & Resource Visibility

- [x] Show number of hosts, CPU, memory available on each host (`/hosts`, `/hosts/:uuid`)
- [x] Show Keepalive state (alive/offline from `last_seen`, see `docs/inventory-views.md`)
- [x] Show XML of the VM (`/vms/:agent_id/:uuid`)
- [ ] Show running VM CPU and memory usage in UI (usage vs. allocated configuration)
- [ ] Show networks and storage pools configured in KVM host
- [ ] Show network interfaces and virtual disks configured inside the VM

## 4. Clustering & High Availability (Primary / Replica)

- [ ] TLS configuration for primary / replica communication
- [ ] Primary / Replica state synchronization & catch-up protocol
- [ ] Floating IP configuration for server failover
- [ ] Test primary / replica failover (TLS + floating IP verification)

## 5. Security, Users & Access Control

- [ ] TLS configuration for server / agent WebSocket/gRPC channel
- [ ] User management, being able to create users, log in, etc.
- [ ] GUI for user management
- [ ] User permissions

## 6. APIs & Integrations

- [ ] Everything available through API for integration
- [ ] CLI client (`svmm-cli`)
- [ ] MCP server for LLM tool integration

## 7. Packaging & Distribution

- [ ] Packages for SLES (RPM / zypper spec and systemd units)
- [ ] Packages for Mac OS X (brew formula for agent/CLI)
- [ ] Containerized deployment artifacts (Containerfile / Compose)
