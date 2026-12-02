// donts3pRecoveryLauncher: the program launchd spawns for org.donts3p.recovery.
//
// launchd pins an SMAppService agent to the cdhash it saw at registration
// (the job's LWCR). Ad-hoc builds change that hash every release, so after an
// update the old registration refused to spawn the new supervisor
// (OS_REASON_CODESIGNING / EX_CONFIG) until the app was opened again. This
// launcher is built once and committed, so its hash never changes; it execs
// the supervisor that sits next to it, which launchd does not re-check.
// Rebuild only with Scripts/build-launcher.sh, and only when this file changes.
#include <libproc.h>
#include <string.h>
#include <unistd.h>

int main(int argc, char *argv[]) {
    (void)argc;
    // launchd spawns BundleProgram by a bundle-relative path, so argv[0] and
    // _NSGetExecutablePath are relative to a cwd of "/"; ask the kernel instead.
    char resolved[PROC_PIDPATHINFO_MAXSIZE];
    static const char name[] = "donts3pRecoverySupervisor";
    if (proc_pidpath(getpid(), resolved, sizeof resolved) <= 0) return 71;  // EX_OSERR
    char *slash = strrchr(resolved, '/');
    if (slash == NULL || (size_t)(slash + 1 - resolved) + sizeof name > sizeof resolved) return 71;
    memcpy(slash + 1, name, sizeof name);
    argv[0] = resolved;
    execv(resolved, argv);
    return 127;
}
