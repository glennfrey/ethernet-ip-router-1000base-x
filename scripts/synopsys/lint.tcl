# VC SpyGlass Lint batch flow for one synthesizable top.
# No rule disables or waivers are applied by this script.

set FLOW_NAME "lint"
if {[catch {
    set SCRIPT_DIR [file dirname [file normalize [info script]]]
    source [file join $SCRIPT_DIR common.tcl]

    set_app_var enable_lint true
    vcsg_analyze_and_elaborate

    configure_lint_setup -goal lint_rtl
    check_lint

    report_lint -file [file join $OUTPUT_DIR lint_summary.rpt]
    report_lint -limit 0 -verbose \
        -file [file join $OUTPUT_DIR lint_all_violations.rpt]

    vcsg_write_flow_status "ANALYSIS_COMPLETED_REVIEW_REQUIRED" \
        "Lint commands completed; inspect summary and all violations before judging the design."
    puts "VC_SG_FLOW_STATUS=ANALYSIS_COMPLETED_REVIEW_REQUIRED"
} result options]} {
    set details [dict get $options -errorinfo]
    puts stderr "VC_SG_FLOW_ERROR=$result"
    puts stderr "$details"
    if {[info exists OUTPUT_DIR]} {
        vcsg_write_flow_status "FLOW_EXECUTION_FAILED" $result
    }
    puts "VC_SG_FLOW_STATUS=FLOW_EXECUTION_FAILED"
    exit 2
}

exit 0
