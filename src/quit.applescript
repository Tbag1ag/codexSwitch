use framework "AppKit"

-- Fetch and terminate only the same Codex process that passed preflight.
-- NSRunningApplication.terminate requests a normal quit. Never force quit.
on run argv
    set bundleID to "com.openai.codex"
    set runningApps to current application's NSRunningApplication's runningApplicationsWithBundleIdentifier:bundleID
    set appCount to runningApps's |count|() as integer
    if appCount > 1 then error "Multiple Codex instances"
    if appCount = 0 then
        if argv is {"status"} then return "stopped"
        error "Process changed"
    end if
    set targetApp to runningApps's firstObject()
    set actualPath to targetApp's bundleURL()'s |path|() as text
    set actualPID to targetApp's processIdentifier() as text
    if argv is {"status"} then return actualPID & tab & actualPath
    if (count of argv) is not 3 then error "Invalid arguments"
    if item 1 of argv is not "quit" then error "Invalid action"
    considering case
        if actualPID is not (item 2 of argv) or actualPath is not (item 3 of argv) then error "Process changed"
    end considering
    if not (targetApp's terminate() as boolean) then error "Quit declined"
    repeat 120 times
        if targetApp's isTerminated() as boolean then return "stopped"
        delay 0.5
    end repeat
    error "Timed out"
end run
