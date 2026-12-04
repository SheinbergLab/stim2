# examples/animation/anim_twarp.tcl
# Pendulum under a world-time warp, played from a traj trajectory
# Demonstrates: replay of a PRECOMPUTED path (dlsh `traj`, no live physics),
#               the `sampled` traj model (stored samples, hermite or linear),
#               and a world clock that can JUMP, with an optional blank --
#               the stimulus side of a transsaccadic timing-change paradigm.
#
#   world time  tau(t) = rate * t + offset        t = display time this pass
#   bob         traj::pos $traj tau
#
# A jump adds D seconds to offset. With a blank, the rod and bob hide for
# blank_ms while world time keeps running, so they reappear where tau says.
# ~40 ms stands in for a saccade (the fixation control); ~250 ms is
# Deubel-style post-saccadic blanking.
#
# Why a pendulum: a jump at a TURN (v ~ 0) is mostly a change in timing --
# the bob moves only ~(1/2) g sin(theta0) D^2 -- while the same D at the
# BOTTOM moves it v_max * D. The Ghost shows where the unwarped bob would be.
#
# Controls (workbench):
#   Setup     amplitude, swing time, rod length, swings per pass;
#             Source (sampled | analytic: the same player on either model),
#             Interp + Sample step (try linear at 50 ms to see the corners)
#   Playback  Play / Pause / Restart / Jump now;  Rate;  Loop
#   Jump      one jump per pass, by D with a blank, triggered at landmark
#             (turn | bottom) k, or by the next SACCADE onset
#   Saccade gate  accept onsets within a tolerance of a direction
#   Display   rod, pivot, ghost
#
# Saccade trigger: dserv's online detector (processors/saccade.c, turned on
# with emSaccadeEnable on the dserv) publishes proc/saccade/event; this
# script binds it with stim::bind (stimess), so stim2 must be linked to that
# dserv (::dservhost, as under ESS). The handler records a gated onset and
# the next frame jumps, swapTag'd {TWARP JUMP} so ESS logs its flip -- the
# pattern of transsacc/displace_stim.tcl. twarp_late_draw N (ms) wins back a
# frame of latency where stim2 has flip timestamps (not on a Mac).
#
# Console (the same procs the controls call):
#   twarp_at_landmark turn 2 0.15 40     schedule (adds to the Jump panel's)
#   twarp_at 2.0 -0.1 250                schedule at display time 2.0 s
#   twarp_jump 0.1 40                    jump now
#   twarp_set_jump 1 saccade turn 1 0.15 40   jump on the next saccade onset
#   twarp_saccade_gate 0 30              ... only rightward (+-30 deg) ones
#   twarp_late_draw 2                    draw 2 ms before the vblank
#   twarp_events                         fired jumps as text
#   twarp_log / twarp_save /tmp/r.dgz    per-frame log dg, for analysis after
#
# The per-frame driver is a pre-script, not animateCustom: it reads the
# double-precision StimTimeF (what the log records) and owns pass restarts.
# It makes no puts: on a rig stdout can cost ~45 ms (11 frames at 240 Hz).

# --- traj >= 1.2 (the sampled model) ---------------------------------------
# Until dlsh.zip carries 1.2, fall back to a dlsh checkout ($TRAJ_DIR, or
# ~/src/dlsh/vfs/lib/traj).
if { [catch { package require traj 1.2 }] } {
    set _dir [expr {[info exists ::env(TRAJ_DIR)] ? $::env(TRAJ_DIR) :
                    [file join $::env(HOME) src dlsh vfs lib traj]}]
    if { ![file exists [file join $_dir traj.tcl]] } {
        unset _dir
        error "anim_twarp needs traj >= 1.2: rebuild dlsh.zip or set TRAJ_DIR"
    }
    catch { package forget traj }
    source [file join $_dir traj.tcl]
    unset _dir
}

namespace eval twarp {
    # models
    variable src      {}      ;# analytic pendulum dict
    variable smp      {}      ;# sampled dict made from it
    variable traj     {}      ;# the one being played (src or smp)
    variable dur      0.0     ;# world-time length of one pass (s)
    variable pivot_x  0.0
    variable pivot_y  6.0
    variable L        8.0
    # objects
    variable pivot {} ; variable rod {} ; variable bob {} ; variable ghost {}
    # clock
    variable playing  0
    variable paused   0
    variable t_paused 0.0
    variable started  0
    variable t0       0.0     ;# StimTimeF (ms) at the start of this pass
    variable rate     1.0
    variable offset   0.0
    variable loop     1
    variable hide_until -1.0  ;# StimTimeF (ms); rod/bob hidden before this
    # schedule
    variable schedule {}      ;# console-added: {t_display_s D blank_ms label}
    variable panel_on 1       ;# the Jump panel's one scheduled jump
    variable panel_at turn
    variable panel_k  2
    variable panel_D  0.15
    variable panel_blank 40
    variable pending  {}      ;# this pass's armed events
    variable panel_trigger landmark   ;# landmark | saccade
    # saccade trigger (proc/saccade/event, dserv processors/saccade.c)
    #   idle   not armed      armed  waiting for a gated onset
    #   fire   the next frame jumps      done   fired this pass
    variable sac_state  idle
    variable sac_bound  0
    variable sac_dir    0.0   ;# gate: onset direction (deg, 0 = right, 90 = up)
    variable sac_tol    180.0 ;#       +- tolerance; 180 = any direction
    variable sac_info   {}    ;# accepted onset: {t_sample t_onset amp dir peak dur ds_ts}
    variable sac_seen   0     ;# events received (any kind)
    variable sac_gated  0     ;# onsets rejected by the direction gate
    # display
    variable show_rod 1 ; variable show_pivot 1 ; variable show_ghost 0
    # log
    variable log      twarp_log
    variable events   {}      ;# fired: {label t D blank_ms jump_dva speed}
}

# ============================================================
# Setup (rebuilds the scene)
#   theta0_deg  amplitude           swing_s  turn-to-turn time (s)
#   L           rod length (dva)    nswings  swings per pass
#   source      sampled | analytic  interp   hermite | linear
#   dt_ms       sample step (ms)
# On screen g is in dva/s^2 and has no natural value, so the rod length and
# swing time are chosen and g is solved: half period = 2K(k)/w0, w0^2 = g/L.
# ============================================================
proc twarp_setup { {theta0_deg 60} {swing_s 1.2} {L 8.0} {nswings 4}
                   {source sampled} {interp hermite} {dt_ms 5} } {
    set th0 [expr {$theta0_deg * 3.141592653589793 / 180.0}]
    set qK  [traj::pendulum::ellipK [expr {sin($th0/2.0)}]]
    set w0  [expr {2.0*$qK/$swing_s}]
    set g   [expr {$L*$w0*$w0}]
    set nswings [expr {int($nswings)}]
    set dur [expr {$nswings * $swing_s}]
    set py  [expr {0.75*$L}]               ;# keeps the swing on screen

    set twarp::src [traj::pendulum::make $th0 $L $g $dur -pivot_y $py]
    # 1 s tail: a forward jump near the end of a pass still has real samples
    set twarp::smp [traj::sampled::from_traj $twarp::src [expr {$dt_ms/1000.0}] \
                        -t1 [expr {$dur + 1.0}] -interp $interp]
    set twarp::traj [expr {$source eq "analytic" ? $twarp::src : $twarp::smp}]
    set twarp::dur $dur
    set twarp::L $L
    set twarp::pivot_y $py

    glistInit 1
    resetObjList

    set r [polygon] ; polytype $r lines ; polycolor $r 0.7 0.7 0.7
    polyverts $r [dl_flist 0.0 0.0] [dl_flist $py [expr {$py - $L}]]
    priorityObj $r -1
    set gh [polygon] ; polycirc $gh 1 ; scaleObj $gh 0.8 0.8
    polycolor $gh 0.5 0.8 1.0 0.35
    priorityObj $gh -1
    set b [polygon] ; polycirc $b 1 ; scaleObj $b 0.8 0.8
    polycolor $b 1.0 0.8 0.2
    set p [polygon] ; polycirc $p 1 ; scaleObj $p 0.3 0.3
    polycolor $p 0.6 0.6 0.6
    translateObj $p 0.0 $py
    set twarp::rod $r ; set twarp::ghost $gh ; set twarp::bob $b ; set twarp::pivot $p
    objName $b twarp_bob

    # the driver; pre-scripts run whether or not the object is visible
    addPreScript $p twarp_update
    foreach o [list $r $gh $b $p] { glistAddObject $o 0 }
    glistSetDynamic 0 1
    glistSetCurGroup 0

    twarp_log_reset
    twarp_apply_display
    twarp_place 0.0 0.0 1
    glistSetVisible 1
    twarp_start
    redraw
    return [format "L=%.2f dva g=%.1f dva/s^2 %d swings x %.2f s, %s (%d samples, %s)" \
                $L $g $nswings $swing_s $source [dict get $twarp::smp n] $interp]
}

# position the rod/bob at world time tau (and the ghost at tau0)
proc twarp_place { tau tau0 vis } {
    lassign [traj::pos $twarp::traj $tau] x y
    translateObj $twarp::bob $x $y
    polyverts $twarp::rod [dl_flist $twarp::pivot_x $x] [dl_flist $twarp::pivot_y $y]
    setVisible $twarp::bob $vis
    setVisible $twarp::rod [expr {$vis && $twarp::show_rod}]
    if { $twarp::show_ghost } {
        lassign [traj::pos $twarp::traj $tau0] gx gy
        translateObj $twarp::ghost $gx $gy
    }
    return [list $x $y]
}

proc twarp_apply_display {} {
    if { $twarp::pivot eq "" } return
    setVisible $twarp::pivot $twarp::show_pivot
    setVisible $twarp::ghost $twarp::show_ghost
    setVisible $twarp::rod   $twarp::show_rod
}

# ============================================================
# Schedule
# ============================================================
# at display time t_s (seconds into each pass)
proc twarp_at { t_s D {blank_ms 0} {label ""} } {
    lappend twarp::schedule [list [expr {double($t_s)}] [expr {double($D)}] $blank_ms $label]
    return [llength $twarp::schedule]
}

# display time of landmark k (1-based), assuming no earlier jump this pass
proc twarp_landmark_time { name k } {
    set m [traj::landmarks $twarp::traj]
    if { ![dict exists $m $name] } { error "no landmark '$name' (have: [dict keys $m])" }
    set ts [dict get $m $name]
    if { $k < 1 || $k > [llength $ts] } { error "$name has [llength $ts] entries" }
    return [expr {[lindex $ts [expr {$k-1}]] / $twarp::rate}]
}

proc twarp_at_landmark { name k D {blank_ms 0} {lead_s 0.0} } {
    return [twarp_at [expr {[twarp_landmark_time $name $k] - $lead_s}] $D $blank_ms "$name$k"]
}

proc twarp_clear {} { set twarp::schedule {} ; set twarp::pending {} }

proc twarp_jump { D {blank_ms 0} } {
    lappend twarp::pending [list -1.0 [expr {double($D)}] $blank_ms now]
}

# ============================================================
# Saccade trigger: the jump fires on the first frame after an accepted
# saccade ONSET (event 1 on proc/saccade/event: dserv's online detector,
# enabled with emSaccadeEnable). As in transsacc/displace_stim.tcl, the
# handler only RECORDS the onset; the frame driver applies the jump, so the
# frame that carries it is known (and swapTag'd: ESS logs its flip). One
# saccade jump per pass; each pass re-arms.
#
# The value is DSERV_DOUBLE[11], arriving base64 (dserv's wire form):
#   {event t_sample t_onset from_h from_v h v amp dir peak_vel dur}
# A plain list of 11 numbers also works (headless tests).
# ============================================================
proc twarp::decode_saccade { v } {
    if { [llength $v] == 11 && [string is double -strict [lindex $v 0]] } {
        return $v
    }
    if { [catch { binary decode base64 $v } bytes] } { return {} }
    if { [binary scan $bytes d11 vals] != 1 } { return {} }
    return $vals
}

proc twarp::on_saccade { v } {
    variable sac_state
    variable sac_seen
    variable sac_dir
    variable sac_tol
    variable sac_gated
    variable sac_info
    incr sac_seen
    set vals [decode_saccade $v]
    if { [llength $vals] != 11 } return
    lassign $vals ev t_sample t_onset from_h from_v h v_ amp dir peak dur
    if { int($ev) != 1 || $sac_state ne "armed" } return
    set d [expr {fmod(abs($dir - $sac_dir), 360.0)}]
    if { $d > 180.0 } { set d [expr {360.0 - $d}] }
    if { $d > $sac_tol } { incr sac_gated ; return }
    # the datapoint's own dserv timestamp (us), for latency on dserv's clock
    set ds_ts -1
    catch { set ds_ts [lindex $::dsVals(proc/saccade/event) 2] }
    set sac_info [list $t_sample $t_onset $amp $dir $peak $dur $ds_ts]
    set sac_state fire
}

# subscribe once (needs stimess and a dserv link: ::dservhost)
proc twarp_saccade_bind {} {
    if { $twarp::sac_bound } { return 1 }
    if { [catch { package require stimess }] } {
        error "saccade trigger needs the stimess package"
    }
    set r [stim::bind proc/saccade/event {v} -mode event -handler ::twarp::on_saccade]
    set twarp::sac_bound 1
    return $r
}

# gate: onset direction within tol of dir (deg); tol 180 accepts any
proc twarp_saccade_gate { dir tol } {
    set twarp::sac_dir $dir
    set twarp::sac_tol $tol
    return
}

# stimLateDraw (ms before the vblank; 0 = off): draw late so an onset that
# arrives mid-period still makes the next flip. Refused where stim2 has no
# flip timestamps (a Mac) -- the error is returned, not raised.
proc twarp_late_draw { ms } {
    if { [info commands stimLateDraw] eq "" } { return "no stimLateDraw in this stim2" }
    if { [catch { stimLateDraw $ms } err] } { return "late draw refused: $err" }
    return [stimLateDraw]
}

proc twarp::tag { payload } {
    if { [info commands swapTag] ne "" } { catch { swapTag $payload } }
}

# this pass's events: the Jump panel's (if on and valid) + the console's
proc twarp_arm {} {
    set ev $twarp::schedule
    set twarp::sac_state idle
    if { $twarp::panel_on && $twarp::panel_trigger eq "saccade" } {
        set twarp::sac_state armed
    } elseif { $twarp::panel_on } {
        if { ![catch { twarp_landmark_time $twarp::panel_at $twarp::panel_k } t] } {
            lappend ev [list $t $twarp::panel_D $twarp::panel_blank \
                            "$twarp::panel_at$twarp::panel_k"]
        }
    }
    set twarp::pending [lsort -real -index 0 $ev]
}

# ============================================================
# Clock
# ============================================================
proc twarp_start {} {
    set twarp::started 0
    set twarp::paused 0
    set twarp::playing 1
}
proc twarp_stop {} { set twarp::playing 0 }

proc twarp_begin_pass { now } {
    set twarp::started 1
    set twarp::t0 $now
    set twarp::offset 0.0
    set twarp::hide_until -1.0
    twarp_arm
}

proc twarp_update {} {
    if { !$twarp::playing } { return }
    set now $::StimTimeF
    if { !$twarp::started } { twarp_begin_pass $now }
    if { $twarp::paused } {
        # hold display time: slide the pass start along with the clock
        set twarp::t0 [expr {$now - $twarp::t_paused*1000.0}]
    }
    set t [expr {($now - $twarp::t0) / 1000.0}]
    set tau [expr {$twarp::rate * $t + $twarp::offset}]

    # end of pass: loop (this frame starts the next pass) or stop
    if { $tau > $twarp::dur } {
        if { !$twarp::loop } { set twarp::playing 0 ; return }
        twarp_begin_pass $now
        set t 0.0 ; set tau 0.0
    }

    # an accepted saccade onset (recorded by twarp::on_saccade): jump now
    if { $twarp::sac_state eq "fire" } {
        set twarp::sac_state done
        lappend twarp::pending [list -1.0 $twarp::panel_D $twarp::panel_blank sac]
    }

    # fire due events in order (a "now" jump is due at once)
    while { [llength $twarp::pending] } {
        set due -1
        set i 0
        foreach e $twarp::pending {
            if { [lindex $e 0] <= $t } { set due $i ; break }
            incr i
        }
        if { $due < 0 } break
        lassign [lindex $twarp::pending $due] te D blank label
        set twarp::pending [lreplace $twarp::pending $due $due]
        lassign [traj::pos $twarp::traj $tau] x0 y0
        set v0 [traj::speed $twarp::traj $tau]
        set twarp::offset [expr {$twarp::offset + $D}]
        set tau [expr {$twarp::rate * $t + $twarp::offset}]
        lassign [traj::pos $twarp::traj $tau] x1 y1
        if { $blank > 0 } { set twarp::hide_until [expr {$now + $blank}] }
        set dx [expr {hypot($x1-$x0, $y1-$y0)}]
        lappend twarp::events [list $label $t $D $blank $dx $v0]
        twarp::tag {TWARP JUMP}
        # eye-side times for a saccade jump (-1 otherwise): t_onset/t_sample
        # on the eye clock (s), ds_ts the event's dserv timestamp (us)
        lassign {-1 -1 -1} ts to dts
        if { $label eq "sac" } { lassign $twarp::sac_info ts to - - - - dts }
        dl_append $twarp::log:ev_t       $now
        dl_append $twarp::log:ev_D       $D
        dl_append $twarp::log:ev_dx      $dx
        dl_append $twarp::log:ev_label   $label
        dl_append $twarp::log:ev_tsample $ts
        dl_append $twarp::log:ev_tonset  $to
        dl_append $twarp::log:ev_dsts    $dts
    }

    # blanks are whole frames; 0.5 ms slack so an edge flip adds none
    set vis [expr {$now >= $twarp::hide_until - 0.5}]
    lassign [twarp_place $tau [expr {$twarp::rate * $t}] $vis] x y
    if { !$twarp::paused } {
        dl_append $twarp::log:frame $now
        dl_append $twarp::log:t     $t
        dl_append $twarp::log:tau   $tau
        dl_append $twarp::log:x     $x
        dl_append $twarp::log:y     $y
        dl_append $twarp::log:vis   $vis
    }
}

# ============================================================
# Log: one dg; per frame {frame (StimTimeF ms) t tau x y vis}, per fired
# jump {ev_t (StimTimeF ms) ev_D (s) ev_dx (dva) ev_label (turn2, sac,
# now, ...) ev_tsample ev_tonset (eye clock, s) ev_dsts (dserv us)}, the
# last three -1 unless the jump was saccade-triggered. Doubles: StimTimeF in
# ms outgrows float32. Frame intervals: dl_diff twarp_log:frame
# ============================================================
proc twarp_log_reset {} {
    set g $twarp::log
    if { [dg_exists $g] } { dg_delete $g }
    dg_create $g
    set twarp::events {}
    foreach c {frame t tau x y ev_t ev_D ev_dx ev_tsample ev_tonset ev_dsts} {
        dl_set $g:$c [dl_dlist]
    }
    dl_set $g:vis [dl_ilist]
    dl_set $g:ev_label [dl_slist]
}
proc twarp_log {} { return $twarp::log }
proc twarp_save { path } { dg_write $twarp::log $path ; return $path }

# fired jumps as text (console only -- never from a frame script)
proc twarp_events { {last 10} } {
    set out {}
    foreach ev [lrange $twarp::events end-[expr {$last-1}] end] {
        lassign $ev label t D blank dx v0
        lappend out [format "%-8s t=%.3f D=%+.3f s blank=%3d ms -> jump %.3f dva (speed %.2f dva/s)" \
                         $label $t $D $blank $dx $v0]
    }
    return [join $out \n]
}

# ============================================================
# Workspace interface
# ============================================================
proc twarp_action { action } {
    switch -- $action {
        play    { if { $twarp::paused } { set twarp::paused 0 } else { twarp_start } }
        pause   {
            if { $twarp::playing && !$twarp::paused } {
                set twarp::t_paused [expr {($::StimTimeF - $twarp::t0)/1000.0}]
                set twarp::paused 1
            }
        }
        restart { twarp_log_reset ; twarp_start }
        jump    { twarp_jump $twarp::panel_D $twarp::panel_blank }
    }
    return
}

proc twarp_set_playback { rate loop } {
    # keep the bob where it is when the rate changes mid-pass
    if { $twarp::started && $rate > 0 } {
        set now $::StimTimeF
        set t   [expr {($now - $twarp::t0)/1000.0}]
        set tau [expr {$twarp::rate*$t + $twarp::offset}]
        set twarp::offset [expr {$tau - $rate*$t}]
    }
    set twarp::rate $rate
    set twarp::loop $loop
    return
}
proc twarp_get_playback { args } { dict create rate $twarp::rate loop $twarp::loop }

# the Jump panel. A landmark jump takes effect at the next pass (or
# Restart); switching to the saccade trigger subscribes and arms at once.
proc twarp_set_jump { on trigger at k D blank_ms } {
    set twarp::panel_on      $on
    set twarp::panel_trigger $trigger
    set twarp::panel_at      $at
    set twarp::panel_k       [expr {int($k)}]
    set twarp::panel_D       $D
    set twarp::panel_blank   [expr {int($blank_ms)}]
    if { $on && $trigger eq "saccade" } {
        twarp_saccade_bind
        if { $twarp::sac_state eq "idle" } { set twarp::sac_state armed }
    } else {
        set twarp::sac_state idle
    }
    return
}
proc twarp_get_jump { args } {
    dict create on $twarp::panel_on trigger $twarp::panel_trigger \
        at $twarp::panel_at k $twarp::panel_k \
        D $twarp::panel_D blank_ms $twarp::panel_blank
}

proc twarp_get_gate { args } { dict create dir $twarp::sac_dir tol $twarp::sac_tol }

proc twarp_set_display { rod pivot ghost } {
    set twarp::show_rod $rod ; set twarp::show_pivot $pivot ; set twarp::show_ghost $ghost
    twarp_apply_display
    return
}
proc twarp_get_display { args } {
    dict create rod $twarp::show_rod pivot $twarp::show_pivot ghost $twarp::show_ghost
}

if { [llength [info commands workspace::setup]] } {
    workspace::reset
    workspace::setup twarp_setup {
        theta0_deg {float 10 170 5 60 "Amplitude" deg}
        swing_s    {float 0.4 3.0 0.1 1.2 "Swing time" s}
        L          {float 2.0 14.0 0.5 8.0 "Rod length" dva}
        nswings    {int 2 10 1 4 "Swings per pass"}
        source     {choice {sampled analytic} sampled "Source"}
        interp     {choice {hermite linear} hermite "Interp"}
        dt_ms      {choice {2 5 17 50} 5 "Sample step (ms)"}
    } -adjusters {twarp_actions twarp_playback twarp_jumppanel twarp_gate twarp_display} \
      -label "Pendulum time warp"

    workspace::adjuster twarp_actions {
        play    {action "Play"}
        pause   {action "Pause"}
        restart {action "Restart"}
        jump    {action "Jump now"}
    } -target {} -proc twarp_action -label "Playback"

    workspace::adjuster twarp_playback {
        rate {float 0.25 2.0 0.05 1.0 "Rate"}
        loop {bool 1 "Loop"}
    } -target {} -proc twarp_set_playback -getter twarp_get_playback -label "Clock"

    workspace::adjuster twarp_jumppanel {
        on       {bool 1 "Jump each pass"}
        trigger  {choice {landmark saccade} landmark "Trigger"}
        at       {choice {turn bottom} turn "At landmark"}
        k        {int 1 10 1 2 "Landmark #"}
        D        {float -0.4 0.4 0.01 0.15 "Jump D" s}
        blank_ms {int 0 500 10 40 "Blank" ms}
    } -target {} -proc twarp_set_jump -getter twarp_get_jump -label "Jump"

    workspace::adjuster twarp_gate {
        dir {float -180 180 5 0 "Saccade direction" deg}
        tol {float 5 180 5 180 "Tolerance (180 = any)" deg}
    } -target {} -proc twarp_saccade_gate -getter twarp_get_gate -label "Saccade gate"

    workspace::adjuster twarp_display {
        rod   {bool 1 "Rod"}
        pivot {bool 1 "Pivot"}
        ghost {bool 0 "Ghost (unwarped)"}
    } -target {} -proc twarp_set_display -getter twarp_get_display -label "Display"
}

# Build so the demo shows something when sourced directly.
twarp_setup
