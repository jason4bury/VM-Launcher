<p align="center">
  <img src="assets/VM-Launcher.png" alt="VM Launcher icon" width="128">
</p>

# VM Launcher

Your VirtualBox, VMware and Hyper-V virtual machines in one list: start, stop and snapshot them.

![Version](https://img.shields.io/badge/version-v1.05-blue) ![Platform](https://img.shields.io/badge/platform-Windows-0078D6) ![PowerShell](https://img.shields.io/badge/PowerShell-5.1-5391FE) ![Licence](https://img.shields.io/badge/licence-MIT-green) ![Last commit](https://img.shields.io/github/last-commit/jason4bury/VM-Launcher)

## ✨ Features

VM Launcher is a PowerShell/WPF tool that shows every virtual machine on your PC, from VirtualBox, VMware Workstation and Hyper-V, in one list. It works through each program's own tools (`VBoxManage`, `vmrun`, Hyper-V's PowerShell commands), so the machines stay exactly as those programs keep them.

- **One list**: name, program, system (such as Windows 11, 64-bit), memory, processors, snapshots, and what each is doing (Running, Paused, Saved or Suspended, Off), kept up to date every few seconds.
- **A tab for each program** (VirtualBox, VMware, Hyper-V) with how many machines it has; **All** shows them under a heading for each program. **Show** all or just the running ones; **Find** by name, with **Clear**.
- **Start** in a window or **Start in background** (no window, for servers); **Shut down** properly, **Turn off** (asks first), **Pause** and **Resume**, **Save state** (Suspend in VMware).
- **Snapshots**: see a machine's snapshots, **Take snapshot...** with a name, and **Go back to it** (asks first).
- **Open in VirtualBox / VMware / Hyper-V Manager** and **Show folder**.
- **Extra folders** of VMware machines that aren't in VMware's library: add and remove them.
- Remembers the window's size and place; light and dark looks, Help and an About box.

## 🖼️ Screenshots

![VM Launcher with six made-up machines, one picked to show its buttons and snapshots](docs/screenshots/main-window.png)

## 📋 Requirements

- Windows 10 or 11.
- Windows PowerShell 5.1 (built into Windows) with .NET Framework 4.7.2 or later.
- At least one of: **VirtualBox**, **VMware Workstation** (Pro or Player; `vmrun` is needed for starting and stopping), **Hyper-V** (turned on in Windows; managing it needs administrator rights, or membership of the Hyper-V Administrators group).

## 📦 Installation

1. Download `VM-Launcher-v1.04.zip` from the [latest release](../../releases/latest) and unzip it wherever you like to keep it.
2. Double-click **VM Launcher.cmd** in the unzipped folder. It makes a **VM Launcher** shortcut there and in the Start menu, and starts the tool. From then on, use the shortcut, the Start menu or a pinned taskbar button.

Nothing is installed and no Windows settings are changed. The shortcut runs the script with PowerShell's execution policy bypassed for that run only.

**From the repo:** clone it and double-click **Start VM Launcher.cmd**.

### Why no exe

Home tools used to ship as PS2EXE exes, and antivirus programs (ESET among them) kept flagging those exes as generic trojans by mistake. A plain script and a shortcut give the same one-click start without the false alarms, and you can read exactly what runs.

### Build a release

Double-click **Build.cmd** in the repo folder. It reads `build.json`, checks every script for syntax errors and that `$script:AppVersion` matches the newest `CHANGELOG.md` entry, runs PSScriptAnalyzer if it's installed, copies the release files into `..\Builds\VM Launcher v<version>\`, zips that folder for the GitHub release, refreshes `..\Builds\VM Launcher.lnk` (what the Home Launcher starts) and scans the result with ESET's command-line scanner if it's installed.

## 🚀 Usage

1. Start VM Launcher (the shortcut, the Start menu, or **VM Launcher.cmd**). Your machines are listed.
2. Pick one and press **Start** (or double-click it). The buttons on the right stop, pause and save it, and work with its snapshots.
3. For Hyper-V machines, start VM Launcher as administrator.

## ⚙️ Configuration

**Where settings live:** everything VM Launcher stores is in `%APPDATA%\VM Launcher\`. It stays on your PC and is never inside the repo or the `Builds\` folder, so rebuilding or updating can't touch it.

- `settings.json`: extra folders of VMware machines, the window's size and the look.
- `VM Launcher.log`: what was started, stopped and snapshotted, and anything that went wrong.

`VM_LAUNCHER_VBOXMANAGE`, `VM_LAUNCHER_VMRUN` and `VM_LAUNCHER_VMWARE_INVENTORY` (environment variables) point it at other copies of `VBoxManage`, `vmrun` and VMware's `inventory.vmls`, when they aren't in the usual places.

## 📝 Changelog

See [CHANGELOG.md](CHANGELOG.md).

## 📄 Licence

[MIT](LICENSE). Copyright (c) 2026 Jason Rhodes.

Created by Jason Rhodes, built with Claude (Anthropic).