# Shared setup for the VC Static / VC SpyGlass Tcl flows.
# Expected environment: REPO_ROOT, TOP_MODULE, RTL_FILELIST, WORK_DIR, OUTPUT_DIR.

proc vcsg_require_env {name} {
    if {![info exists ::env($name)] || $::env($name) eq ""} {
        error "Required environment variable $name is not set"
    }
    return $::env($name)
}

proc vcsg_write_flow_status {status message} {
    if {![info exists ::OUTPUT_DIR] || $::OUTPUT_DIR eq ""} {
        return
    }
    file mkdir $::OUTPUT_DIR
    set path [file join $::OUTPUT_DIR flow_status.txt]
    set channel [open $path w]
    puts $channel "status=$status"
    puts $channel "message=$message"
    if {[info exists ::TOP_MODULE]} {
        puts $channel "top=$::TOP_MODULE"
    }
    close $channel
}

set SCRIPT_DIR [file dirname [file normalize [info script]]]
set REPO_ROOT [file normalize [vcsg_require_env REPO_ROOT]]
set TOP_MODULE [vcsg_require_env TOP_MODULE]
set RTL_FILELIST [file normalize [vcsg_require_env RTL_FILELIST]]
set WORK_DIR [file normalize [vcsg_require_env WORK_DIR]]
set OUTPUT_DIR [file normalize [vcsg_require_env OUTPUT_DIR]]

file mkdir $WORK_DIR
file mkdir $OUTPUT_DIR

puts "VC_SG_SETUP: repository=$REPO_ROOT"
puts "VC_SG_SETUP: top=$TOP_MODULE"
puts "VC_SG_SETUP: source_filelist=$RTL_FILELIST"
puts "VC_SG_SETUP: work_directory=$WORK_DIR"
puts "VC_SG_SETUP: report_directory=$OUTPUT_DIR"

# Resolve repository-relative entries into a run-local VCS filelist. This keeps
# analysis independent of the caller's working directory and leaves source
# manifests readable and stable in version control.
proc vcsg_resolve_filelist {manifest repo_root work_dir} {
    if {![file readable $manifest]} {
        error "Cannot read RTL filelist: $manifest"
    }

    set input [open $manifest r]
    set output_path [file join $work_dir resolved_sources.f]
    set output [open $output_path w]
    set source_count 0

    while {[gets $input line] >= 0} {
        set entry [string trim $line]
        if {$entry eq "" || [string index $entry 0] eq "#"} {
            continue
        }

        if {[file pathtype $entry] eq "relative"} {
            set entry [file join $repo_root $entry]
        }
        set entry [file normalize $entry]
        if {![file readable $entry]} {
            close $input
            close $output
            error "RTL source is not readable: $entry"
        }

        # VCS filelist syntax accepts quoted paths. Escape the two characters
        # that could otherwise terminate or alter a quoted path.
        set quoted [string map [list \\ \\\\ \" \\\"] $entry]
        puts $output "\"$quoted\""
        incr source_count
    }

    close $input
    close $output
    if {$source_count == 0} {
        error "RTL filelist contains no sources: $manifest"
    }
    puts "VC_SG_SETUP: resolved_sources=$source_count"
    return $output_path
}

proc vcsg_analyze_and_elaborate {} {
    set resolved_filelist [vcsg_resolve_filelist \
        $::RTL_FILELIST $::REPO_ROOT $::WORK_DIR]
    analyze -format verilog -vcs [list -f $resolved_filelist]
    elaborate $::TOP_MODULE
}

# Optional release/site-specific additions, normally reset declarations after
# their syntax has been checked against the installed tool documentation.
proc vcsg_read_extra_constraints {} {
    if {[info exists ::env(VC_SG_EXTRA_CONSTRAINTS)] &&
        $::env(VC_SG_EXTRA_CONSTRAINTS) ne ""} {
        set extra [file normalize $::env(VC_SG_EXTRA_CONSTRAINTS)]
        if {![file readable $extra]} {
            error "VC_SG_EXTRA_CONSTRAINTS is not readable: $extra"
        }
        puts "VC_SG_SETUP: extra_constraints=$extra"
        source $extra
    }
}
