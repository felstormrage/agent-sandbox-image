#!/usr/bin/env bash
# Boot a host qcow2 under QEMU, log in on the serial console, and check the
# basic host contract. Intended for CI after the disk artifact is built.
set -euo pipefail

qcow="${1:?usage: smoke-test-qcow2.sh <qcow2> <console-password> <kairos|fedora>}"
password="${2:?console password is required}"
flavor="${3:?flavor must be kairos or fedora}"

case "${flavor}" in
    kairos|fedora) ;;
    *) echo "unknown flavor: ${flavor}" >&2; exit 2 ;;
esac

command -v qemu-system-x86_64 >/dev/null
command -v expect >/dev/null

firmware_code="/usr/share/OVMF/OVMF_CODE_4M.fd"
firmware_vars="/usr/share/OVMF/OVMF_VARS_4M.fd"
if [[ ! -f "${firmware_code}" || ! -f "${firmware_vars}" ]]; then
    firmware_code="/usr/share/OVMF/OVMF_CODE.fd"
    firmware_vars="/usr/share/OVMF/OVMF_VARS.fd"
fi
if [[ ! -f "${firmware_code}" || ! -f "${firmware_vars}" ]]; then
    echo "OVMF firmware not found" >&2
    exit 1
fi

# Prefer KVM when the runner exposes it; TCG is the portable fallback. TCG is
# slow enough that the boot timeout below has to be generous.
accel="tcg"
cpu="max"
if [[ -r /dev/kvm && -w /dev/kvm ]]; then
    probe_status=0
    timeout 10 qemu-system-x86_64 -machine q35,accel=kvm -cpu host -m 128 \
        -display none -serial none -monitor none -no-reboot -S \
        >/dev/null 2>&1 || probe_status=$?
    if [[ ${probe_status} -eq 124 ]]; then
        accel="kvm"
        cpu="host"
    fi
fi

vars_copy="$(mktemp)"
cp "${firmware_vars}" "${vars_copy}"
trap 'rm -f "${vars_copy}"' EXIT

export SMOKE_QCOW="${qcow}"
export SMOKE_PASSWORD="${password}"
export SMOKE_FLAVOR="${flavor}"
export SMOKE_CODE="${firmware_code}"
export SMOKE_VARS="${vars_copy}"
export SMOKE_ACCEL="${accel}"
export SMOKE_CPU="${cpu}"

expect <<'EOF'
set timeout 1800

# Keep the serial console visible: when a boot fails, the last firmware or
# kernel message is the only useful diagnostic in the CI log.
log_user 1
puts "Booting $env(SMOKE_FLAVOR) image (accel=$env(SMOKE_ACCEL), cpu=$env(SMOKE_CPU))"

spawn qemu-system-x86_64 -machine q35,accel=$env(SMOKE_ACCEL) -cpu $env(SMOKE_CPU) \
    -m 4096 -smp 2 \
    -drive if=pflash,format=raw,readonly=on,file=$env(SMOKE_CODE) \
    -drive if=pflash,format=raw,file=$env(SMOKE_VARS) \
    -drive file=$env(SMOKE_QCOW),if=none,id=smokedisk,format=qcow2,snapshot=on \
    -device virtio-blk-pci,drive=smokedisk,bootindex=1 \
    -netdev user,id=n0 -device virtio-net-pci,netdev=n0 \
    -display none -serial stdio -monitor none -no-reboot -boot order=c

# Wait for the login prompt and prove we have a shell. The getty can start
# before cloud-init/bootc has created the user on first boot, so retry a few
# times instead of assuming the first prompt accepts the credentials.
#
# Avoid expect's (?i) flag here: the gatekeeper optimization in expect 5.45 is
# case-sensitive and silently skips the regex when the prompt uses different
# capitalization (for example "Password:"). The phase variable keeps the
# "Last login: ..." line that follows a successful login from being mistaken
# for another login prompt.
set phase "login"
set attempts 0
set logged_in 0
while {!$logged_in} {
    expect {
        # This must come before the generic login pattern: both strings can be
        # present in the same read, and expect picks the first matching pattern
        # rather than the earliest match in the buffer.
        -re {Login incorrect} {
            puts "Serial login rejected the credentials; retrying"
            set phase "login"
            exp_continue
        }
        -re {[Ll]ogin: *} {
            if {$phase eq "login"} {
                incr attempts
                if {$attempts > 10} {
                    puts "FAILED: too many serial login attempts"
                    exit 1
                }
                send "nithin\r"
                set phase "password"
            }
            exp_continue
        }
        -re {[Pp]assword: *} {
            if {$phase eq "password"} {
                send "$env(SMOKE_PASSWORD)\r"
                set phase "shell"
                # login prints "Login incorrect" quickly on a rejected
                # password. Wait for that message before sending the shell
                # marker, otherwise the marker is fed back to the login
                # prompt as the next username and the retry never converges.
                set timeout 10
                expect {
                    -re {Login incorrect} {
                        puts "Serial login rejected the credentials; retrying"
                        set phase "login"
                    }
                    timeout {}
                }
                set timeout 1800
                if {$phase eq "shell"} {
                    # Print the marker with printf so the echoed command line
                    # contains "SMOKE%cREADY" rather than the marker itself. A
                    # plain echo would be echoed before the shell runs it, and
                    # a quoted empty string would be removed by the shell.
                    send "bash -lc 'printf \"SMOKE%cREADY\\n\" _'\r"
                }
            }
            exp_continue
        }
        -re "SMOKE_READY" {
            set logged_in 1
        }
        timeout {
            puts "Timed out waiting for the serial login prompt"
            exit 1
        }
        eof {
            puts "QEMU exited before login"
            exit 1
        }
    }
}
puts "Logged in on the serial console"

set timeout 300

proc run_check {command label} {
    send "bash -lc '$command; echo $label=\$?'\r"
    expect {
        -re "$label=(\[0-9\]+)" {
            if {$expect_out(1,string) != 0} {
                puts "FAILED: $label"
                exit 1
            }
            puts "ok: $label"
        }
        timeout {
            puts "Timed out waiting for $label"
            exit 1
        }
        eof {
            puts "QEMU exited while running $label"
            exit 1
        }
    }
}

run_check {sudo -n true} SUDO_POLICY
run_check {sudo -n /usr/sbin/sshd -T | grep -qix "passwordauthentication no"} SSH_POLICY
run_check {systemctl is-active --quiet sshd} SSHD_ACTIVE

if {$env(SMOKE_FLAVOR) eq "kairos"} {
    run_check {runsc --version} RUNSC
    run_check {firecracker --version} FIRECRACKER
    run_check {sudo -n podman info >/dev/null} PODMAN
    run_check {test -x /usr/bin/kairos-auto-update} AUTO_UPDATE_BINARY
    run_check {systemctl is-enabled --quiet kairos-auto-update.timer} AUTO_UPDATE_TIMER
    run_check {systemctl is-enabled --quiet kairos-update-healthcheck.timer} HEALTHCHECK_TIMER
} else {
    run_check {sudo -n bootc status >/dev/null} BOOTC_STATUS
    run_check {systemctl is-active --quiet firewalld} FIREWALLD
    run_check {systemctl is-active --quiet auditd} AUDITD
    run_check {systemctl is-active --quiet fail2ban} FAIL2BAN
}

send "sudo -n /usr/bin/systemctl poweroff\r"
expect {
    eof {}
    timeout {
        puts "Timed out waiting for poweroff"
        exit 1
    }
}

puts "Boot smoke test passed for $env(SMOKE_FLAVOR)"
exit 0
EOF
