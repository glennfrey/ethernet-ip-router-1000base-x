# VC SpyGlass CDC batch flow for pcs_1000base_x.
# Reports after each stage are cumulative. No waivers or false paths are added.

set FLOW_NAME "cdc"
if {[catch {
    set SCRIPT_DIR [file dirname [file normalize [info script]]]
    source [file join $SCRIPT_DIR common.tcl]

    set CONSTRAINT_FILE [file normalize [vcsg_require_env CONSTRAINT_FILE]]
    if {![file readable $CONSTRAINT_FILE]} {
        error "Cannot read CDC constraint file: $CONSTRAINT_FILE"
    }

    set_app_var enable_cdc true
    vcsg_analyze_and_elaborate
    read_sdc $CONSTRAINT_FILE
    vcsg_read_extra_constraints

    set stage_number 0
    foreach stage {setup integ sync struct} {
        incr stage_number
        set stage_label [format "%02d_%s" $stage_number $stage]
        puts "VC_SG_CDC_STAGE_BEGIN=$stage"
        check_cdc -type $stage
        puts "VC_SG_CDC_STAGE_COMMAND_COMPLETED=$stage"

        # This is a cumulative report after the named stage, not a claim that
        # the stage passed or that only that stage's violations are present.
        report_cdc -verbose -limit 0 -file \
            [file join $OUTPUT_DIR "cdc_after_${stage_label}.rpt"]
    }

    report_cdc -file [file join $OUTPUT_DIR cdc_summary.rpt]
    report_cdc -verbose -limit 0 \
        -file [file join $OUTPUT_DIR cdc_all_violations.rpt]

    vcsg_write_flow_status "ANALYSIS_COMPLETED_REVIEW_REQUIRED" \
        "All CDC stage commands completed; inspect setup, integrity, synchronization, and structural findings."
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
