# GNU Make 4+; all startup logic lives here. Run from the root or use make -C.
ifeq ($(filter-out 0 1 2 3,$(firstword $(subst ., ,$(MAKE_VERSION)))),)
$(error GNU Make 4.0 or newer is required; on macOS use gmake)
endif
ifeq ($(filter oneshell,$(.FEATURES)),)
$(error This GNU Make build must support .ONESHELL)
endif

.DEFAULT_GOAL := help
.ONESHELL:
.NOTPARALLEL:
.PHONY: help install build dev deploy stop status logs

# Detect the Make executable's platform, not the terminal's OS environment.
# Linux Make inside WSL follows the Linux path even if OS=Windows_NT is inherited.
ifneq ($(findstring linux,$(MAKE_HOST)),)
PLATFORM := linux
else ifneq ($(findstring darwin,$(MAKE_HOST)),)
PLATFORM := macos
else ifneq ($(or $(findstring mingw,$(MAKE_HOST)),$(findstring Windows,$(MAKE_HOST)),$(findstring windows,$(MAKE_HOST))),)
PLATFORM := windows
else
$(error Unsupported GNU Make host: $(MAKE_HOST); use native GNU Make or Linux Make in WSL)
endif

ifneq ($(word 2,$(filter dev deploy stop,$(MAKECMDGOALS))),)
$(error Run dev, deploy and stop separately, not in the same Make invocation)
endif

export PROJECT_ROOT := $(CURDIR)
export PLATFORM
export UV ?= uv
export NODE ?= node
ifeq ($(PLATFORM),windows)
export NPM ?= npm.cmd
SHELL := cmd.exe
.SHELLFLAGS := /d /s /c
else
export NPM ?= npm
SHELL := /bin/bash
.SHELLFLAGS := -Eeuo pipefail -c
endif

export DEPLOY_BACKEND_HOST ?= 127.0.0.1
export DEPLOY_BACKEND_PORT ?= 8000
export DEPLOY_FRONTEND_HOST ?= 0.0.0.0
export DEPLOY_FRONTEND_PORT ?= 8081
export DEPLOY_PUBLIC_URL ?= http://202.120.22.16:18181
# Bounded health requests; these overrides are also used by isolated smoke tests.
export STARTUP_TIMEOUT ?= 60

define POSIX_COMMON
BACKEND_DIR="$$PROJECT_ROOT/backend"
FRONTEND_DIR="$$PROJECT_ROOT/frontend"
RUN_DIR="$$PROJECT_ROOT/.run"
LOG_DIR="$$RUN_DIR/logs"
BACKEND_PID=""
FRONTEND_PID=""
require_command() {
	if ! command -v "$$1" >/dev/null 2>&1; then
		echo "[ERROR] Missing required command: $$1" >&2
		return 1
	fi
}
require_project() {
	test -d "$$BACKEND_DIR" && test -d "$$FRONTEND_DIR" || {
		echo "[ERROR] Run make from the project root, or use make -C <project>." >&2
		return 1
	}
}
ensure_env_files() {
	local directory
	for directory in "$$BACKEND_DIR" "$$FRONTEND_DIR"; do
		if [[ ! -f "$$directory/.env" ]]; then
			cp "$$directory/.env.example" "$$directory/.env"
			echo "[INFO] Created $$directory/.env"
		fi
	done
}
ensure_frontend_dependencies() {
	if [[ ! -d "$$FRONTEND_DIR/node_modules" ]]; then
		(cd "$$FRONTEND_DIR" && "$$NPM" ci)
	fi
}
validate_port() {
	if [[ ! "$$2" =~ ^[0-9]{1,5}$$ ]] || (( 10#$$2 < 1 || 10#$$2 > 65535 )); then
		echo "[ERROR] $$1 must be an integer between 1 and 65535." >&2
		return 1
	fi
}
validate_timeout() {
	if [[ ! "$$STARTUP_TIMEOUT" =~ ^[0-9]{1,4}$$ ]] || (( 10#$$STARTUP_TIMEOUT < 1 )); then
		echo "[ERROR] STARTUP_TIMEOUT must be a positive integer." >&2
		return 1
	fi
}
ensure_port_free() {
	if ! "$$NODE" -e 'const net = require("node:net"); const server = net.createServer(); server.once("error", () => process.exit(1)); server.listen({host: process.argv[1], port: Number(process.argv[2])}, () => server.close());' "$$1" "$$2"; then
		echo "[ERROR] Port $$1:$$2 is already in use or unavailable." >&2
		return 1
	fi
}
health_host() {
	case "$$1" in
		0.0.0.0|::|"[::]") echo "127.0.0.1" ;;
		*:* ) printf '[%s]\n' "$$1" ;;
		*) printf '%s\n' "$$1" ;;
	esac
}
pid_alive() {
	[[ "$$1" =~ ^[0-9]+$$ ]] && kill -0 "$$1" 2>/dev/null || return 1
	# kill -0 also succeeds for zombies; those no longer serve requests.
	local state
	state="$$(ps -o stat= -p "$$1" 2>/dev/null)" || return 1
	[[ -n "$$state" && "$$state" != *Z* ]]
}
http_healthy() {
	local code
	code="$$(curl --noproxy '*' --max-time 2 --silent --output /dev/null --write-out '%{http_code}' "$$1")" || return 1
	[[ "$$code" == 2?? ]]
}
wait_http() {
	local url="$$1" pid="$$2" deadline
	deadline=$$((SECONDS + 10#$$STARTUP_TIMEOUT))
	while (( SECONDS < deadline )); do
		if ! pid_alive "$$pid"; then return 1; fi
		if http_healthy "$$url"; then return 0; fi
		sleep 0.25
	done
	return 1
}
collect_tree() {
	local child
	while IFS= read -r child; do
		[[ -z "$$child" ]] && continue
		collect_tree "$$child"
		printf '%s\n' "$$child"
	done < <(ps -eo pid=,ppid= | awk -v parent="$$1" '$$2 == parent { print $$1 }')
}
stop_pid() {
	local pid="$$1" descendants target attempt remaining
	pid_alive "$$pid" || return 0
	descendants="$$(collect_tree "$$pid")"
	# Every token comes from ps and is a PID, never from user configuration.
	for target in $$descendants "$$pid"; do
		kill -TERM "$$target" 2>/dev/null || true
	done
	for attempt in {1..20}; do
		remaining=0
		for target in $$descendants "$$pid"; do
			if pid_alive "$$target"; then remaining=1; fi
		done
		if [[ "$$remaining" -eq 0 ]]; then return 0; fi
		sleep 0.25
	done
	for target in $$descendants "$$pid"; do
		if pid_alive "$$target"; then kill -KILL "$$target" 2>/dev/null || true; fi
	done
}
stop_from_pid_file() {
	local name="$$1" file="$$RUN_DIR/$$1.pid" pid
	if [[ -f "$$file" ]]; then
		pid="$$(head -n 1 "$$file")"
		stop_pid "$$pid"
		rm -f -- "$$file" "$$RUN_DIR/$$name.health-url"
		echo "[OK] $$name stopped (or already exited)."
	else
		echo "[INFO] $$name: no PID file"
	fi
}
check_pid_file() {
	local file="$$RUN_DIR/$$1.pid" pid
	if [[ -f "$$file" ]]; then
		pid="$$(head -n 1 "$$file")"
		if pid_alive "$$pid"; then
			echo "[ERROR] $$1 is already running with PID $$pid. Use make stop first." >&2
			return 1
		fi
		rm -f -- "$$file" "$$RUN_DIR/$$1.health-url"
	fi
}
cleanup_started() {
	local exit_code=$$?
	trap - EXIT INT TERM
	echo "[INFO] Stopping services started by this invocation..."
	if [[ "$$DEPLOYING" -eq 0 ]]; then
		# Job-control groups survive their leaders, so an orphaned grandchild
		# is still ours to stop after the service itself has crashed.
		local group members member
		for group in "$$FRONTEND_PID" "$$BACKEND_PID"; do
			[[ -z "$$group" ]] && continue
			members="$$(ps -eo pid=,pgid=,stat= | awk -v group="$$group" '$$2 == group && $$3 !~ /^Z/ { print $$1 }')"
			kill -TERM -- "-$$group" 2>/dev/null || true
			for member in $$members; do stop_pid "$$member"; done
		done
	else
		stop_pid "$$FRONTEND_PID"
		stop_pid "$$BACKEND_PID"
	fi
	if [[ -n "$$FRONTEND_PID" ]]; then wait "$$FRONTEND_PID" 2>/dev/null || true; fi
	if [[ -n "$$BACKEND_PID" ]]; then wait "$$BACKEND_PID" 2>/dev/null || true; fi
	if [[ "$$DEPLOYING" -eq 1 ]]; then
		# Remove only records owned by this invocation.
		if [[ -n "$$FRONTEND_PID" ]]; then rm -f -- "$$RUN_DIR/frontend.pid" "$$RUN_DIR/frontend.health-url"; fi
		if [[ -n "$$BACKEND_PID" ]]; then rm -f -- "$$RUN_DIR/backend.pid" "$$RUN_DIR/backend.health-url"; fi
	fi
	exit "$$exit_code"
}
start_detached() {
	if [[ "$$PLATFORM" == linux ]] && command -v setsid >/dev/null 2>&1; then
		exec setsid "$$@"
	else
		exec nohup "$$@"
	fi
}
require_project
endef

define WINDOWS_COMMON
Set-StrictMode -Version Latest
$$ErrorActionPreference = "Stop"
$$backendDir = Join-Path $$env:PROJECT_ROOT "backend"
$$frontendDir = Join-Path $$env:PROJECT_ROOT "frontend"
function Require-Command([string]$$Name) {
	if ($$null -eq (Get-Command $$Name -ErrorAction SilentlyContinue)) {
		throw "Missing required command: $$Name"
	}
}
function Invoke-Checked([string]$$Command, [string[]]$$Arguments) {
	& $$Command @Arguments
	if ($$LASTEXITCODE -ne 0) { throw "$$Command failed with exit code $$LASTEXITCODE" }
}
function Initialize-Environment {
	foreach ($$directory in @($$backendDir, $$frontendDir)) {
		$$file = Join-Path $$directory ".env"
		if (-not (Test-Path -LiteralPath $$file)) {
			Copy-Item -LiteralPath (Join-Path $$directory ".env.example") -Destination $$file
			Write-Host "[INFO] Created $$file"
		}
	}
}
function Initialize-FrontendDependencies {
	if (-not (Test-Path -LiteralPath (Join-Path $$frontendDir "node_modules"))) {
		Push-Location -LiteralPath $$frontendDir
		try { Invoke-Checked $$env:NPM @("ci") } finally { Pop-Location }
	}
}
function Assert-PortFree([int]$$Port) {
	$$listener = New-Object System.Net.Sockets.TcpListener([System.Net.IPAddress]::Any, $$Port)
	$$listener.Server.ExclusiveAddressUse = $$true
	try { $$listener.Start() } catch { throw "Port $$Port is already in use or unavailable." } finally { $$listener.Stop() }
}
function Wait-HttpReady([string]$$Url, [System.Diagnostics.Process]$$Process) {
	$$timeout = 0
	if (-not [int]::TryParse($$env:STARTUP_TIMEOUT, [ref]$$timeout) -or $$timeout -lt 1) {
		throw "STARTUP_TIMEOUT must be a positive integer."
	}
	$$deadline = (Get-Date).AddSeconds($$timeout)
	while ((Get-Date) -lt $$deadline) {
		$$Process.Refresh()
		if ($$Process.HasExited) { return $$false }
		try {
			$$response = Invoke-WebRequest -UseBasicParsing -Uri $$Url -TimeoutSec 2
			if ($$response.StatusCode -ge 200 -and $$response.StatusCode -lt 300) { return $$true }
		} catch {}
		Start-Sleep -Milliseconds 250
	}
	return $$false
}
function Stop-ProcessTree([System.Diagnostics.Process]$$Process) {
	if ($$null -eq $$Process) { return }
	$$Process.Refresh()
	if (-not $$Process.HasExited) { & taskkill.exe /PID $$Process.Id /T /F *> $$null }
}
if (-not (Test-Path -LiteralPath $$backendDir) -or -not (Test-Path -LiteralPath $$frontendDir)) {
	throw "Run make from the project root, or use make -C <project>."
}
endef

define WINDOWS_JOB
# Closing this handle kills the entire job, including children whose parents
# already exited. Windows also closes it if the supervising shell is killed.
Add-Type -TypeDefinition @'
using System;
using System.ComponentModel;
using System.Diagnostics;
using System.Runtime.InteropServices;
public sealed class EconomistStartupJob : IDisposable {
	[StructLayout(LayoutKind.Sequential)]
	private struct BasicLimits {
		public long ProcessTime, JobTime;
		public uint Flags;
		public UIntPtr MinimumWorkingSet, MaximumWorkingSet;
		public uint ActiveProcessLimit;
		public UIntPtr Affinity;
		public uint PriorityClass, SchedulingClass;
	}
	[StructLayout(LayoutKind.Sequential)]
	private struct IoCounters {
		public ulong ReadOperations, WriteOperations, OtherOperations;
		public ulong ReadBytes, WriteBytes, OtherBytes;
	}
	[StructLayout(LayoutKind.Sequential)]
	private struct ExtendedLimits {
		public BasicLimits Basic;
		public IoCounters Io;
		public UIntPtr ProcessMemory, JobMemory, PeakProcessMemory, PeakJobMemory;
	}
	[DllImport("kernel32.dll", CharSet = CharSet.Unicode, SetLastError = true)]
	private static extern IntPtr CreateJobObject(IntPtr attributes, string name);
	[DllImport("kernel32.dll", SetLastError = true)]
	private static extern bool SetInformationJobObject(IntPtr job, int infoClass, IntPtr info, uint length);
	[DllImport("kernel32.dll", SetLastError = true)]
	private static extern bool AssignProcessToJobObject(IntPtr job, IntPtr process);
	[DllImport("kernel32.dll")]
	private static extern bool CloseHandle(IntPtr handle);
	private IntPtr handle;
	public EconomistStartupJob() {
		handle = CreateJobObject(IntPtr.Zero, null);
		if (handle == IntPtr.Zero) throw new Win32Exception(Marshal.GetLastWin32Error());
		var limits = new ExtendedLimits();
		limits.Basic.Flags = 0x2000; // JOB_OBJECT_LIMIT_KILL_ON_JOB_CLOSE
		int length = Marshal.SizeOf(limits);
		IntPtr data = Marshal.AllocHGlobal(length);
		try {
			Marshal.StructureToPtr(limits, data, false);
			if (!SetInformationJobObject(handle, 9, data, (uint)length)) {
				int error = Marshal.GetLastWin32Error();
				Dispose();
				throw new Win32Exception(error);
			}
		} finally { Marshal.FreeHGlobal(data); }
	}
	public void Add(Process process) {
		if (!AssignProcessToJobObject(handle, process.Handle))
			throw new Win32Exception(Marshal.GetLastWin32Error());
	}
	public void Dispose() {
		if (handle != IntPtr.Zero) { CloseHandle(handle); handle = IntPtr.Zero; }
	}
}
'@
$$startupJob = New-Object EconomistStartupJob
endef

ifeq ($(PLATFORM),windows)

# Native GNU Make implements .ONESHELL for non-POSIX shells as a cmd batch.
# Keep that batch to one PowerShell invocation. The complete script is defined
# in this Makefile and passed in the environment, without multiline cmd quoting
# or writing a maintained .ps1 file. User configuration remains separate data.
define WINDOWS_help
Write-Host "Platform: windows (native GNU Make + Windows PowerShell)"
Write-Host "make install / build / dev"
Write-Host "deploy / stop / status / logs require Linux, macOS or WSL."
endef

define WINDOWS_install
$(WINDOWS_COMMON)
Require-Command $$env:UV
Require-Command $$env:NODE
Require-Command $$env:NPM
Initialize-Environment
Push-Location -LiteralPath $$backendDir
try { Invoke-Checked $$env:UV @("sync") } finally { Pop-Location }
Push-Location -LiteralPath $$frontendDir
try { Invoke-Checked $$env:NPM @("ci") } finally { Pop-Location }
endef

define WINDOWS_build
$(WINDOWS_COMMON)
Require-Command $$env:NODE
Require-Command $$env:NPM
Initialize-Environment
Initialize-FrontendDependencies
Push-Location -LiteralPath $$frontendDir
try { Invoke-Checked $$env:NPM @("run", "build") } finally { Pop-Location }
endef

define WINDOWS_dev
$(WINDOWS_COMMON)
Require-Command $$env:UV
Require-Command $$env:NODE
Require-Command $$env:NPM
Assert-PortFree 8000
Assert-PortFree 3000
Initialize-Environment
Initialize-FrontendDependencies
$$backendProcess = $$null
$$frontendProcess = $$null
$(WINDOWS_JOB)
try {
	$$uvPath = (Get-Command $$env:UV).Source
	$$npmPath = (Get-Command $$env:NPM).Source
	Write-Host "[INFO] Starting backend with hot reload..."
	$$backendProcess = Start-Process -FilePath $$uvPath -ArgumentList @("run", "dev") -WorkingDirectory $$backendDir -NoNewWindow -PassThru
	$$startupJob.Add($$backendProcess)
	if (-not (Wait-HttpReady "http://127.0.0.1:8000/health" $$backendProcess)) { throw "Backend failed to become ready." }
	Write-Host "[INFO] Starting frontend with hot reload..."
	# cmd.exe executes npm.cmd; explicit quoting also handles command paths with spaces.
	$$npmArguments = '/d /s /c ""{0}" run dev"' -f $$npmPath
	$$frontendProcess = Start-Process -FilePath $$env:ComSpec -ArgumentList $$npmArguments -WorkingDirectory $$frontendDir -NoNewWindow -PassThru
	$$startupJob.Add($$frontendProcess)
	if (-not (Wait-HttpReady "http://127.0.0.1:3000" $$frontendProcess)) { throw "Frontend failed to become ready." }
	Write-Host "[OK] EconomistAgent is running. Press Ctrl+C to stop both services."
	Write-Host "Frontend: http://127.0.0.1:3000"
	Write-Host "Backend: http://127.0.0.1:8000/health"
	while (-not $$backendProcess.HasExited -and -not $$frontendProcess.HasExited) {
		Start-Sleep -Milliseconds 250
		$$backendProcess.Refresh()
		$$frontendProcess.Refresh()
	}
	throw "A service exited unexpectedly."
} finally {
	Stop-ProcessTree $$frontendProcess
	Stop-ProcessTree $$backendProcess
	$$startupJob.Dispose()
	Write-Host "[OK] EconomistAgent stopped."
}
endef

define WINDOWS_unsupported
Write-Error "Native Windows background deployment is not supported. Run this command inside WSL with Linux GNU Make and Linux dependencies."; exit 1
endef

WINDOWS_deploy = $(WINDOWS_unsupported)
WINDOWS_stop = $(WINDOWS_unsupported)
WINDOWS_status = $(WINDOWS_unsupported)
WINDOWS_logs = $(WINDOWS_unsupported)
export ECONOMIST_STARTUP_SCRIPT = $(WINDOWS_$@)

help install build dev deploy stop status logs:
	@powershell.exe -NoLogo -NoProfile -ExecutionPolicy Bypass -Command "& ([scriptblock]::Create([Environment]::GetEnvironmentVariable('ECONOMIST_STARTUP_SCRIPT')))"

else

help:
	@printf '%s\n' "Platform: $$PLATFORM (GNU Make + Bash)" \
		"make install  Install dependencies and initialize missing .env files" \
		"make build    Build the static frontend" \
		"make dev      Run both services with hot reload; Ctrl+C stops them" \
		"make deploy   Build frontend and start both services in the background" \
		"make stop     Stop background deployment" \
		"make status   Check deployment processes and HTTP health" \
		"make logs     Show the last 100 lines of both deployment logs"

install:
	@$(POSIX_COMMON)
	require_command "$$UV"
	require_command "$$NODE"
	require_command "$$NPM"
	ensure_env_files
	(cd "$$BACKEND_DIR" && "$$UV" sync)
	(cd "$$FRONTEND_DIR" && "$$NPM" ci)

build:
	@$(POSIX_COMMON)
	require_command "$$NODE"
	require_command "$$NPM"
	ensure_env_files
	ensure_frontend_dependencies
	(cd "$$FRONTEND_DIR" && "$$NPM" run build)

dev:
	@$(POSIX_COMMON)
	require_command "$$UV"
	require_command "$$NODE"
	require_command "$$NPM"
	require_command curl
	validate_timeout
	ensure_port_free "127.0.0.1" 8000
	ensure_port_free "0.0.0.0" 3000
	ensure_env_files
	ensure_frontend_dependencies
	DEPLOYING=0
	# Separate job groups keep Ctrl+C in the supervising shell until cleanup completes.
	set -m
	trap cleanup_started EXIT
	trap 'exit 130' INT
	trap 'exit 143' TERM
	echo "[INFO] Starting backend with hot reload..."
	(cd "$$BACKEND_DIR" && exec "$$UV" run dev) &
	BACKEND_PID=$$!
	if ! wait_http "http://127.0.0.1:8000/health" "$$BACKEND_PID"; then
		echo "[ERROR] Backend failed to become ready." >&2
		exit 1
	fi
	echo "[INFO] Starting frontend with hot reload..."
	(cd "$$FRONTEND_DIR" && exec "$$NPM" run dev) &
	FRONTEND_PID=$$!
	if ! wait_http "http://127.0.0.1:3000" "$$FRONTEND_PID"; then
		echo "[ERROR] Frontend failed to become ready." >&2
		exit 1
	fi
	echo "[OK] EconomistAgent is running. Press Ctrl+C to stop both services."
	echo "Frontend: http://127.0.0.1:3000"
	echo "Backend: http://127.0.0.1:8000/health"
	while pid_alive "$$BACKEND_PID" && pid_alive "$$FRONTEND_PID"; do sleep 0.25; done
	echo "[ERROR] A service exited unexpectedly." >&2
	exit 1

deploy:
	@$(POSIX_COMMON)
	require_command "$$UV"
	require_command "$$NODE"
	require_command "$$NPM"
	require_command curl
	require_command nohup
	validate_timeout
	validate_port DEPLOY_BACKEND_PORT "$$DEPLOY_BACKEND_PORT"
	validate_port DEPLOY_FRONTEND_PORT "$$DEPLOY_FRONTEND_PORT"
	check_pid_file backend
	check_pid_file frontend
	ensure_port_free "$$DEPLOY_BACKEND_HOST" "$$DEPLOY_BACKEND_PORT"
	ensure_port_free "$$DEPLOY_FRONTEND_HOST" "$$DEPLOY_FRONTEND_PORT"
	ensure_env_files
	ensure_frontend_dependencies
	echo "[INFO] Building frontend..."
	(cd "$$FRONTEND_DIR" && "$$NPM" run build)
	mkdir -p "$$LOG_DIR"
	DEPLOYING=1
	trap cleanup_started EXIT
	trap 'exit 130' INT
	trap 'exit 143' TERM
	backend_url="http://$$(health_host "$$DEPLOY_BACKEND_HOST"):$$DEPLOY_BACKEND_PORT/health"
	frontend_url="http://$$(health_host "$$DEPLOY_FRONTEND_HOST"):$$DEPLOY_FRONTEND_PORT/__health"
	echo "[INFO] Starting backend..."
	(cd "$$BACKEND_DIR" && start_detached env BACKEND_HOST="$$DEPLOY_BACKEND_HOST" BACKEND_PORT="$$DEPLOY_BACKEND_PORT" "$$UV" run serve) >"$$LOG_DIR/backend.log" 2>&1 < /dev/null &
	BACKEND_PID=$$!
	printf '%s\n' "$$BACKEND_PID" >"$$RUN_DIR/backend.pid"
	printf '%s\n' "$$backend_url" >"$$RUN_DIR/backend.health-url"
	if ! wait_http "$$backend_url" "$$BACKEND_PID"; then
		echo "[ERROR] Backend failed to become ready. See $$LOG_DIR/backend.log" >&2
		exit 1
	fi
	echo "[INFO] Starting frontend..."
	(cd "$$FRONTEND_DIR" && start_detached env FRONTEND_HOST="$$DEPLOY_FRONTEND_HOST" FRONTEND_PORT="$$DEPLOY_FRONTEND_PORT" API_ORIGIN="http://$$(health_host "$$DEPLOY_BACKEND_HOST"):$$DEPLOY_BACKEND_PORT" "$$NODE" scripts/serve-static.mjs) >"$$LOG_DIR/frontend.log" 2>&1 < /dev/null &
	FRONTEND_PID=$$!
	printf '%s\n' "$$FRONTEND_PID" >"$$RUN_DIR/frontend.pid"
	printf '%s\n' "$$frontend_url" >"$$RUN_DIR/frontend.health-url"
	if ! wait_http "$$frontend_url" "$$FRONTEND_PID"; then
		echo "[ERROR] Frontend failed to become ready. See $$LOG_DIR/frontend.log" >&2
		exit 1
	fi
	trap - EXIT INT TERM
	echo "[OK] EconomistAgent deployment is running."
	echo "Frontend local: http://$$(health_host "$$DEPLOY_FRONTEND_HOST"):$$DEPLOY_FRONTEND_PORT"
	echo "Frontend public: $$DEPLOY_PUBLIC_URL"
	echo "Backend health: $$backend_url"
	echo "Logs: $$LOG_DIR"
	echo "Stop: make stop"

stop:
	@$(POSIX_COMMON)
	stop_from_pid_file frontend
	stop_from_pid_file backend

status:
	@$(POSIX_COMMON)
	require_command curl
	result=0
	for name in backend frontend; do
		file="$$RUN_DIR/$$name.pid"
		if [[ ! -f "$$file" ]] || ! pid_alive "$$(head -n 1 "$$file")"; then
			echo "[ERROR] $$name: not running"
			result=1
			continue
		fi
		if [[ -f "$$RUN_DIR/$$name.health-url" ]]; then
			url="$$(head -n 1 "$$RUN_DIR/$$name.health-url")"
		elif [[ "$$name" == backend ]]; then
			url="http://$$(health_host "$$DEPLOY_BACKEND_HOST"):$$DEPLOY_BACKEND_PORT/health"
		else
			url="http://$$(health_host "$$DEPLOY_FRONTEND_HOST"):$$DEPLOY_FRONTEND_PORT/__health"
		fi
		if http_healthy "$$url"; then
			echo "[OK] $$name: running and healthy ($$url)"
		else
			echo "[ERROR] $$name: running but unhealthy ($$url)"
			result=1
		fi
	done
	exit "$$result"

logs:
	@$(POSIX_COMMON)
	for name in backend frontend; do
		printf '\n%s\n' "--- $$name ---"
		if [[ -f "$$LOG_DIR/$$name.log" ]]; then
			tail -n 100 "$$LOG_DIR/$$name.log"
		else
			echo "[INFO] No $$name log yet."
		fi
	done

endif
