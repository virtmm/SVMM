# SvmmScheduler

Decides **where** an action runs. Callers say what they want
(`SvmmScheduler.submit(:reboot_vm, %{vm_uuid: uuid})`); the scheduler picks the
agent, checks it can take the work and dispatches the command.

- `SvmmScheduler.submit/2`: the only entry point for actions on VMs and agents.
- `SvmmScheduler.Placement`: the placement rules, pure and tested on their own.

Today every action targets something that exists, so the target is its owner. Creating
a VM will choose a host here.
