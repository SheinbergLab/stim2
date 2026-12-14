# inputlay.tcl -- ESS's declared inputs drawn on stim2's overlay
#
# ESS's input registry (dserv lib/ess_inputs-1.0.tm) describes every
# input a system reads -- touch, the dial's cursor, the stick, the
# d-pad, buttons, roam's pose, the sling's pull -- and publishes the
# descriptions live as ess/inputs/declared:
#
#   {version 1 inputs {NAME {kind pointer stream mtouch/event
#        fields {x y type} encoding int sep " " frame screen units px
#        config {ess/screen_w ...} side {role dp ...} events {role ...}
#        meta {...} time_field "" ...} ...}}
#
# This draws them from those descriptions alone, with nothing per system:
#
#   - a 2-D input on the screen (frame screen, in degrees from the
#     centre, or in pixels with the screen geometry in its config) is a
#     disc where it is, a fading trail of its last half second and its
#     name; a gesture's release lingers faintly, and an event (a commit,
#     a release) rings where the input was last visible.
#   - anything else gets a small gauge along the bottom of the screen:
#     a 2-D input in its full_scale circle (or its own range so far), an
#     axis on a track, a dir8 as an arrow, a button as a disc that
#     lights. A state side stream (engaged, the sling's state) is written
#     under it, an event flashes it.
#   - an input is named by its device's label (meta device, set with
#     ::ess::input_label or the rig's `inputs labels` setting), else by
#     its name.
#   - a cursor computed from devices (a pointer with derived_from, the
#     dial) answers: a bearing it commits (meta angle rad_ccw_from_x) is a
#     ray on its sources' gauges, and the other readings of those sources
#     (the joystick's sectors of the same stick) no longer flash.
#
# A field named `show` hides the samples where it is 0; one named `type`
# (0 press, 1 drag, 2 release, 3 move) shows a gesture from press to
# release. Overlay items are named in_<input>_<part>.
#
# The caller feeds it datapoints and asks for the overlay's commands:
#
#   inputlay::declare VALUE            ess/inputs/declared's value; returns
#                                      the datapoints to follow
#   inputlay::feed DP TYPE TS DATA ?ARRIVED?
#                                      a datapoint as dserv sends it (binary
#                                      types base64'd), TS dserv's us;
#                                      ARRIVED the caller's clock (default
#                                      TS); 1 if it is one of the inputs'
#   inputlay::cmds NOW GEOM            the overlay commands for NOW (the
#                                      ARRIVED clock); GEOM {w h halfx
#                                      halfy} the rig's screen
#   inputlay::hide_cmd                 hides every in_* item
#   inputlay::clear_cmd                deletes every in_* item
#   inputlay::datapoints VALUE         the datapoints a declaration names
#                                      (streams, sides, config), changing
#                                      nothing
#   inputlay::has_stream DP            an input reads DP
#   inputlay::reset                    forget the samples (not the
#                                      descriptions)
#
# Used by the live mirror (tools/mirror/mirror.tcl) and replay's movie
# export (tools/lib/replaylib.tcl, -inputs), which feeds a file's records
# with ARRIVED = TS, both on the rig's clock.

namespace eval inputlay {
    variable decl  [dict create]    ;# name -> description
    variable info  [dict create]    ;# name -> what drawing needs
    variable bydp  [dict create]    ;# dp -> {{name role} ...}, role "" the samples
    variable cfgv  [dict create]    ;# config dp -> its values
    variable hist  [dict create]    ;# name -> {{ts arrived vals} ...}
    variable down  [dict create]    ;# name -> a gesture is down
    variable ext   [dict create]    ;# name -> the range seen so far
    variable lastv [dict create]    ;# name -> {x y} last visible, screen degrees
    variable evs   [dict create]    ;# name -> {{arrived role value} ...}
    variable states [dict create]   ;# name -> {role value ...}
    variable made  [dict create]    ;# overlay items set since the last declare

    variable trail_ms  500
    variable linger_ms 300
    variable flash_ms  400
    variable palette {
        {0.38 0.65 0.98} {0.75 0.52 0.99} {0.96 0.45 0.71} {0.20 0.83 0.60}
        {0.98 0.75 0.14} {0.97 0.44 0.44} {0.13 0.83 0.93} {0.64 0.90 0.21}
    }
    variable order {pointer xy axis dir8 buttons}
    variable flags {show band type t frac pressed}
}

# ---------------------------------------------------------------------------
# descriptions
# ---------------------------------------------------------------------------
proc inputlay::declare {value} {
    variable decl; variable info; variable bydp; variable order; variable flags
    variable palette; variable hist; variable made; variable cfgv
    if {[catch {dict get $value inputs} ins] || [catch {dict size $ins}]} { set ins {} }
    # draw in kind order, then by name
    set names {}
    foreach n [lsort [dict keys $ins]] {
        set d [dict get $ins $n]
        if {[catch {dict get $d kind} kind] || [catch {dict get $d stream}]} continue
        set r [lsearch -exact $order $kind]
        lappend names [list [expr {$r < 0 ? 99 : $r}] $n]
    }
    set names [lmap p [lsort -index 0 -integer $names] {lindex $p 1}]

    set old $decl
    set decl [dict create]; set info [dict create]; set bydp [dict create]
    set k 0
    foreach n $names {
        set d [dict get $ins $n]
        set get {{key def} { upvar d d; expr {[dict exists $d $key] ? [dict get $d $key] : $def} }}
        set kind   [dict get $d kind]
        set fields [apply $get fields {}]
        set meta   [apply $get meta {}]
        set i [dict create kind $kind fields $fields \
                   encoding [apply $get encoding float] sep [apply $get sep " "] \
                   width [apply $get width [llength $fields]] \
                   config [apply $get config {}] side [apply $get side {}] \
                   events [apply $get events {}] \
                   color [lindex $palette [expr {$k % [llength $palette]}]]]
        incr k
        # the two fields it moves in: x and y by name, else its first two
        # that are not a flag or a time
        set fx [lsearch -exact $fields x]; set fy [lsearch -exact $fields y]
        if {$fx < 0 || $fy < 0} {
            set xy {}
            foreach f $fields { if {$f ni $flags} { lappend xy [lsearch -exact $fields $f] } }
            lassign [lrange $xy 0 1] fx fy
            if {$fy eq ""} { set fx -1; set fy -1 }
        }
        dict set i fx $fx; dict set i fy $fy
        dict set i show [lsearch -exact $fields show]
        dict set i type [lsearch -exact $fields type]
        dict set i tf   [lsearch -exact $fields [apply $get time_field ""]]
        # where it is drawn: on the screen, or as a gauge
        set two [expr {$kind in {xy pointer} && $fx >= 0}]
        set frame [apply $get frame device]; set units [apply $get units ""]
        set origin [expr {[dict exists $meta origin] ? [dict get $meta origin] : ""}]
        set place gauge
        if {$two && $frame eq "screen" && $units eq "deg" && $origin in {"" screen_center}} {
            set place screen
        } elseif {$two && $frame eq "screen" && $units eq "px" && "ess/screen_w" in [dict get $i config]} {
            set place px
        }
        dict set i two $two; dict set i place $place
        # the inputs it is computed from, and whether its event values lead
        # with a bearing (the dial's commit: "angle_rad source")
        dict set i from [regexp -all -inline {[^,\s]+} [apply $get derived_from ""]]
        dict set i bearing [expr {[dict exists $meta angle] &&
                                  [dict get $meta angle] eq "rad_ccw_from_x"}]
        dict set i muted 0
        # what it is called on the screen: the device's label when the
        # declaration has one (meta device: "linear slider"), else its name
        dict set i label [expr {[dict exists $meta device] && [string trim [dict get $meta device]] ne "" ?
                                [string trim [dict get $meta device]] : $n}]
        dict set decl $n $d
        dict set info $n $i
        dict lappend bydp [dict get $d stream] [list $n ""]
        foreach {role dp} [dict get $i side] { dict lappend bydp $dp [list $n $role] }
        foreach dp [dict get $i config] { dict lappend bydp $dp [list $n config] }
    }
    # A cursor with events computed from devices (the dial from the stick)
    # is where the answer is. Its sources, and other readings of the same
    # source (the joystick's 8 sectors of that stick), keep their events
    # but do not flash as if they had answered.
    dict for {a ia} $info {
        if {[dict get $ia kind] ne "pointer" || ![llength [dict get $ia events]] ||
            ![llength [dict get $ia from]]} continue
        dict for {b ib} $info {
            if {$b eq $a} continue
            set shared [expr {$b in [dict get $ia from]}]
            foreach s [dict get $ib from] { if {$s in [dict get $ia from]} { set shared 1 } }
            if {$shared} { dict set info $b muted 1 }
        }
    }
    # an input no longer declared loses its samples; its items go at the
    # next cmds
    foreach v {hist down ext lastv evs states} {
        variable $v
        foreach n [dict keys [set $v]] { if {![dict exists $decl $n]} { dict unset $v $n } }
    }
    dict keys $bydp
}
proc inputlay::datapoints {value} {
    set dps {}
    if {[catch {dict get $value inputs} ins] || [catch {dict size $ins}]} { return {} }
    dict for {n d} $ins {
        if {[catch {
            lappend dps [dict get $d stream]
            if {[dict exists $d side]} { foreach {role dp} [dict get $d side] { lappend dps $dp } }
            if {[dict exists $d config]} { lappend dps {*}[dict get $d config] }
        }]} continue
    }
    lsort -unique $dps
}
proc inputlay::has_stream {dp} {
    variable bydp
    if {![dict exists $bydp $dp]} { return 0 }
    expr {[lsearch -exact -index 1 [dict get $bydp $dp] ""] >= 0}
}
proc inputlay::names {} { variable info; dict keys $info }
proc inputlay::reset {} {
    foreach v {hist down lastv evs} { variable $v; set $v [dict create] }
}

# ---------------------------------------------------------------------------
# samples
# ---------------------------------------------------------------------------
# a datapoint's values: binary types are base64 (as the mirror and dserv's
# %get give them), anything else a string split on sep
proc inputlay::values {type data {sep " "}} {
    set fmt [dict get {0 cu* 2 f* 3 d* 4 s* 5 i* 16 w*} \
                 [expr {$type in {0 2 3 4 5 16} ? $type : 0}]]
    if {$type in {0 2 3 4 5 16}} {
        if {[catch {binary scan [binary decode base64 $data] $fmt v}] || ![info exists v]} { return {} }
        return $v
    }
    set data [string trim $data]
    if {$sep eq " "} { return [regexp -all -inline {\S+} $data] }
    lmap f [split $data $sep] { string trim $f }
}

proc inputlay::feed {dp type ts data {arrived ""}} {
    variable bydp; variable cfgv
    if {![dict exists $bydp $dp]} { return 0 }
    if {$arrived eq ""} { set arrived $ts }
    foreach nr [dict get $bydp $dp] {
        lassign $nr n role
        switch -- $role {
            ""      { samples $n $type $ts $data $arrived }
            config  { dict set cfgv $dp [values $type $data] }
            default { side $n $role $type $data $arrived }
        }
    }
    return 1
}

proc inputlay::samples {n type ts data arrived} {
    variable info; variable hist; variable trail_ms; variable down
    set i [dict get $info $n]
    set nf [llength [dict get $i fields]]
    if {[dict get $i encoding] eq "text"} {
        set recs [list [lrange [values $type $data [dict get $i sep]] 0 [expr {$nf - 1}]]]
    } else {
        # a binary record may carry several samples (roam's buffered pose);
        # a file reader may hand its numbers over as text
        set v [values $type $data]
        set w [dict get $i width]
        if {$w < 1} { set w 1 }
        set recs {}
        for {set j 0} {$j + $nf <= [llength $v]} {incr j $w} {
            lappend recs [lrange $v $j [expr {$j + $nf - 1}]]
        }
    }
    if {![llength $recs]} return
    set tf [dict get $i tf]
    set tf0 [expr {$tf >= 0 ? [lindex $recs 0 $tf] : ""}]
    set h [expr {[dict exists $hist $n] ? [dict get $hist $n] : {}}]
    foreach r $recs {
        if {[llength $r] < $nf} continue
        set t $ts
        if {$tf >= 0 && [string is double -strict [lindex $r $tf]] && [string is double -strict $tf0]} {
            set t [expr {$ts + round(([lindex $r $tf] - $tf0) * 1000)}]
        }
        lappend h [list $t $arrived $r]
    }
    # keep the trail's worth (and at least the newest)
    set cut [expr {[lindex $h end 0] - $trail_ms * 1000}]
    set j 0
    while {$j < [llength $h] - 1 && [lindex $h $j 0] < $cut} { incr j }
    dict set hist $n [lrange $h $j end]
}

proc inputlay::side {n role type data arrived} {
    variable info; variable evs; variable states
    set v [values $type $data]
    set v [expr {[llength $v] == 1 ? [lindex $v 0] : [join $v " "]}]
    if {$role in [dict get $info $n events]} {
        dict lappend evs $n [list $arrived $role $v]
    } else {
        dict set states $n $role $v
    }
}

# ---------------------------------------------------------------------------
# drawing
# ---------------------------------------------------------------------------
proc inputlay::f {v} { format %.3f $v }
proc inputlay::rgba {rgb a} { list {*}$rgb [format %.3f $a] }
proc inputlay::num {v} { string is double -strict $v }

# a closed polyline: a circle of radius r at x y
proc inputlay::circle {x y r {n 32}} {
    set p {}
    for {set j 0} {$j <= $n + 1} {incr j} {
        set th [expr {($j % $n) * 6.283185307179586 / $n}]
        lappend p [f [expr {$x + $r * cos($th)}]] [f [expr {$y + $r * sin($th)}]]
    }
    return $p
}

# a sample's position on the screen (degrees) or in its own units, and
# whether it is visible: {x y vis}, "" when it has no position
proc inputlay::position {n i r geom} {
    variable down
    set x [lindex $r [dict get $i fx]]; set y [lindex $r [dict get $i fy]]
    if {![num $x] || ![num $y]} { return "" }
    set vis 1
    set si [dict get $i show]
    set ti [dict get $i type]
    if {$si >= 0 && [num [lindex $r $si]]} {
        set vis [expr {[lindex $r $si] != 0}]
    } elseif {$ti >= 0 && [num [lindex $r $ti]]} {
        # a gesture: press and drag shown, the release where it ended
        set vis [expr {[lindex $r $ti] in {0 1} ? 1 : [lindex $r $ti] == 2 ? 2 : 0}]
    }
    if {[dict get $i place] eq "px"} {
        foreach k {w h halfx halfy} {
            if {![dict exists $geom $k] || ![num [dict get $geom $k]] || [dict get $geom $k] <= 0} { return "" }
        }
        # as ESS's touch_pixels_to_deg: integer halves
        set hw [expr {int([dict get $geom w]) / 2}]; set hh [expr {int([dict get $geom h]) / 2}]
        set x [expr {($x - $hw) * [dict get $geom halfx] / double($hw)}]
        set y [expr {($hh - $y) * [dict get $geom halfy] / double($hh)}]
    }
    list $x $y $vis
}

# the range a gauge is drawn on: full_scale from its config, else the
# largest value seen so far
proc inputlay::extent {n i vals} {
    variable cfgv; variable ext
    foreach dp [dict get $i config] {
        if {[string match *full_scale $dp] && [dict exists $cfgv $dp]} {
            set fs [lindex [dict get $cfgv $dp] 0]
            if {[num $fs] && $fs > 0} { return [list $fs 1] }
        }
    }
    set m [expr {[dict exists $ext $n] ? [dict get $ext $n] : 0}]
    foreach v $vals { if {[num $v] && abs($v) > $m} { set m [expr {abs($v)}] } }
    dict set ext $n $m
    list [expr {$m > 0 ? $m * 1.1 : 1}] 0
}

# the states written under an input: a 0/1 state by its name when 1,
# anything else as its value
proc inputlay::state_text {n} {
    variable states
    if {![dict exists $states $n]} { return "" }
    set out {}
    dict for {role v} [dict get $states $n] {
        if {$v eq "" || $v eq "0"} continue
        if {$v eq "1"} { lappend out $role; continue }
        if {[num $v]} { set v [format %.3g $v] }
        if {[string length $v] > 14} { set v "[string range $v 0 12]~" }
        lappend out [expr {[num $v] ? "$role $v" : $v}]
    }
    join $out "  "
}

# the input's events still to be shown: {role ...}
proc inputlay::recent_events {n now} {
    variable evs; variable flash_ms
    if {![dict exists $evs $n]} { return {} }
    set keep {}
    foreach e [dict get $evs $n] {
        if {$now - [lindex $e 0] <= $flash_ms * 1000} { lappend keep $e }
    }
    dict set evs $n $keep
    lmap e $keep { lindex $e 1 }
}

# the bearings that inputs computed from n committed lately, to draw on
# n's gauge: {{role angle_rad} ...}
proc inputlay::carried {n now} {
    variable info; variable evs; variable flash_ms
    set out {}
    dict for {a ia} $info {
        if {$n ni [dict get $ia from] || ![dict get $ia bearing]} continue
        if {![dict exists $evs $a]} continue
        foreach e [dict get $evs $a] {
            if {$now - [lindex $e 0] > $flash_ms * 1000} continue
            set th [lindex [lindex $e 2] 0]
            if {[num $th]} { lappend out [list [lindex $e 1] $th] }
        }
    }
    return $out
}

proc inputlay::cmds {now geom} {
    variable info; variable made
    set want [dict create]
    set hx [expr {[dict exists $geom halfx] && [num [dict get $geom halfx]] ? [dict get $geom halfx] : 10.0}]
    set hy [expr {[dict exists $geom halfy] && [num [dict get $geom halfy]] ? [dict get $geom halfy] : 7.5}]
    # gauges: along the bottom, left to right
    set B [expr {max(1.5, min(4.0, 0.2 * $hy))}]
    set gx [expr {-$hx + 0.3 * $B}]
    dict for {n i} $info {
        if {[dict get $i place] ne "gauge"} {
            screen_item want $n $i $now $geom
        } elseif {[has_data $n]} {
            # a gauge only for an input that has said something: one declared
            # but unused (the stick when touch drives the sling) is not drawn
            set w [expr {[dict get $i kind] eq "buttons" ? 0.5 * $B : $B}]
            gauge_item want $n $i $now [expr {$gx + $w / 2}] [expr {-$hy + 0.45 * $B + $w / 2}] $w $B
            set gx [expr {$gx + $w + 0.3 * $B}]
        }
    }
    # what was set before and is not wanted now: hidden, or deleted when its
    # input is gone
    set out [dict values $want]
    foreach name [dict keys $made] {
        if {[dict exists $want $name]} continue
        regexp {^in_(.*)_[a-z]+$} $name -> n
        if {![dict exists $info $n]} {
            lappend out "catch {overlay delete $name}"
            dict unset made $name
        } else {
            lappend out "overlay set $name -show 0"
        }
    }
    foreach name [dict keys $want] { dict set made $name 1 }
    join $out "\n"
}
proc inputlay::has_data {n} {
    variable hist; variable states; variable evs
    expr {[dict exists $hist $n] || [dict exists $states $n] ||
          ([dict exists $evs $n] && [llength [dict get $evs $n]])}
}
proc inputlay::clear_cmd {} {
    variable made
    set made [dict create]
    return {foreach n [overlay names] { if {[string match in_* $n]} { overlay delete $n } }}
}
proc inputlay::hide_cmd {} {
    return {foreach n [overlay names] { if {[string match in_* $n]} { overlay set $n -show 0 } }}
}

# a 2-D input on the screen: disc, trail, name, event ring
proc inputlay::screen_item {wantv n i now geom} {
    upvar $wantv want
    variable hist; variable lastv; variable trail_ms; variable linger_ms
    set rgb [dict get $i color]
    set h [expr {[dict exists $hist $n] ? [dict get $hist $n] : {}}]
    set pos {}
    foreach s $h { lappend pos [position $n $i [lindex $s 2] $geom] }
    set cur [lindex $pos end]
    set x ""
    if {$cur ne ""} {
        lassign $cur x y vis
        set age [expr {($now - [lindex $h end 1]) / 1000.0}]
        if {$vis == 0 || ($vis == 2 && $age > $linger_ms)} { set x "" }
    }
    # where it was last visible, for its events: the dial hides its cursor
    # as it commits, and the commit can arrive after the hide
    for {set j [expr {[llength $pos] - 1}]} {$j >= 0} {incr j -1} {
        set p [lindex $pos $j]
        if {$p ne "" && [lindex $p 2] != 0} { dict set lastv $n [lrange $p 0 1]; break }
    }
    if {$x ne ""} {
        set a [expr {$vis == 2 ? 0.35 : 0.9}]
        dict set want in_${n}_dot "overlay set in_${n}_dot -show 1 -size 0.6 -color {[rgba $rgb $a]} -points {[f $x] [f $y]}"
        set st [state_text $n]
        set lbl [expr {$st eq "" ? [dict get $i label] : "[dict get $i label]  $st"}]
        dict set want in_${n}_lbl "overlay set in_${n}_lbl -show 1 -text [list $lbl] -pos {[f [expr {$x + 0.4}]] [f [expr {$y + 0.25}]]}\
 -anchor sw -size 0.6 -color {[rgba $rgb 0.8]}"
        # the trail: the visible run up to now, newest first, while fresh
        if {$age < $trail_ms} {
            set pts {}
            for {set j [expr {[llength $pos] - 1}]} {$j >= 0} {incr j -1} {
                set p [lindex $pos $j]
                if {$p eq "" || [lindex $p 2] == 0} break
                lappend pts [f [lindex $p 0]] [f [lindex $p 1]]
                # a gesture's stroke starts at its press
                set ti [dict get $i type]
                if {$ti >= 0 && [lindex $h $j 2 $ti] eq "0"} break
            }
            if {[llength $pts] >= 4} {
                dict set want in_${n}_trail "overlay set in_${n}_trail -show 1 -mode line -fade 1 -size 0.15 -color {[rgba $rgb 0.7]} -points {$pts}"
            }
        }
    }
    set ev [recent_events $n $now]
    if {[llength $ev] && [dict exists $lastv $n]} {
        lassign [dict get $lastv $n] ex ey
        dict set want in_${n}_ring "overlay set in_${n}_ring -show 1 -mode line -fade 0 -size 0.12 -color {1 0.9 0.3 0.95} -points {[circle $ex $ey 0.7]}"
        dict set want in_${n}_evt "overlay set in_${n}_evt -show 1 -text [list [join [lsort -unique $ev] " "]] -pos {[f $ex] [f [expr {$ey - 0.85}]]}\
 -anchor n -size 0.6 -color {1 0.9 0.3 0.95}"
    }
}

# anything else: a gauge w across centred at cx cy
proc inputlay::gauge_item {wantv n i now cx cy w B} {
    upvar $wantv want
    variable hist; variable trail_ms
    set rgb [dict get $i color]
    set kind [dict get $i kind]
    set r [expr {$w / 2.0}]
    set ev [recent_events $n $now]
    set car [carried $n $now]
    # its own events flash it, unless the answer is another input's; a
    # bearing committed from it flashes it too
    set own [expr {[dict get $i muted] ? {} : $ev}]
    set flash [expr {[llength $own] || [llength $car]}]
    # the frame, flashing on an event
    set x0 [f [expr {$cx - $r}]]; set x1 [f [expr {$cx + $r}]]
    set y0 [f [expr {$cy - $r}]]; set y1 [f [expr {$cy + $r}]]
    set fc [expr {$flash ? "1 0.9 0.3 0.95" : "0.6 0.65 0.75 0.35"}]
    dict set want in_${n}_box "overlay set in_${n}_box -show 1 -mode line -fade 0 -size [f [expr {0.02 * $B}]] -color {$fc}\
 -points {$x0 $y0 $x1 $y0 $x1 $y1 $x0 $y1 $x0 $y0 $x1 $y0}"
    set ts [f [expr {max(0.45, 0.22 * $B)}]]
    set title [dict get $i label]
    if {$title eq $n && $kind eq "buttons"} { set title [regsub {^button_} $n ""] }
    dict set want in_${n}_ttl "overlay set in_${n}_ttl -show 1 -text [list $title] -pos {[f $cx] [f [expr {$cy + $r + 0.05 * $B}]]}\
 -anchor s -size $ts -color {[rgba $rgb 0.85]}"
    set st [state_text $n]
    set lead [concat [lmap c $car {lindex $c 0}] $ev]
    if {[llength $lead]} { set st [string trim "[join [lsort -unique $lead] " "]  $st"] }
    if {$st ne ""} {
        dict set want in_${n}_st "overlay set in_${n}_st -show 1 -text [list $st] -pos {[f $cx] [f [expr {$cy - $r - 0.04 * $B}]]}\
 -anchor n -size $ts -color {[expr {$flash ? "1 0.9 0.3 0.95" : "0.8 0.82 0.88 0.8"}]}"
    }
    set R [expr {0.42 * $w}]
    # a committed bearing: a ray from the centre, the newest if several
    if {[llength $car]} {
        set th [lindex $car end 1]
        set tx [expr {$cx + $R * cos($th)}]; set ty [expr {$cy + $R * sin($th)}]
        dict set want in_${n}_ray "overlay set in_${n}_ray -show 1 -mode line -fade 0 -size [f [expr {0.05 * $B}]]\
 -color {1 0.9 0.3 0.95} -points {[f $cx] [f $cy] [f $tx] [f $ty]}"
        dict set want in_${n}_rtip "overlay set in_${n}_rtip -show 1 -size [f [expr {0.12 * $B}]] -color {1 0.9 0.3 0.95}\
 -points {[f $tx] [f $ty]}"
    }
    set h [expr {[dict exists $hist $n] ? [dict get $hist $n] : {}}]
    if {![llength $h]} return
    set vals [lindex $h end 2]
    switch -- $kind {
        xy - pointer {
            if {![dict get $i two]} return
            set fx [dict get $i fx]; set fy [dict get $i fy]
            lassign [extent $n $i [list [lindex $vals $fx] [lindex $vals $fy]]] E fs
            if {$fs} {
                dict set want in_${n}_scale "overlay set in_${n}_scale -show 1 -mode line -fade 0 -size [f [expr {0.015 * $B}]]\
 -color {0.6 0.65 0.75 0.4} -points {[circle $cx $cy $R]}"
            }
            # the newest sample (faint when its own show hides it), and the
            # visible run before it
            set si [dict get $i show]
            set pts {}
            for {set j [expr {[llength $h] - 1}]} {$j >= 0} {incr j -1} {
                set v [lindex $h $j 2]
                set x [lindex $v $fx]; set y [lindex $v $fy]
                if {![num $x] || ![num $y]} break
                lappend pts [f [expr {$cx + max(-1.0, min(1.0, $x / $E)) * $R}]] [f [expr {$cy + max(-1.0, min(1.0, $y / $E)) * $R}]]
                if {$si >= 0 && [lindex $v $si] eq "0"} break
            }
            if {[llength $pts] >= 2} {
                set a [expr {$si >= 0 && [lindex $vals $si] eq "0" ? 0.3 : 0.95}]
                dict set want in_${n}_dot "overlay set in_${n}_dot -show 1 -size [f [expr {0.14 * $B}]] -color {[rgba $rgb $a]}\
 -points {[lrange $pts 0 1]}"
            }
            if {[llength $pts] >= 4 && ($now - [lindex $h end 1]) < $trail_ms * 1000} {
                dict set want in_${n}_trail "overlay set in_${n}_trail -show 1 -mode line -fade 1 -size [f [expr {0.04 * $B}]]\
 -color {[rgba $rgb 0.7]} -points {$pts}"
            }
        }
        axis {
            set v [lindex $vals 0]
            if {![num $v]} return
            lassign [extent $n $i [list $v]] E fs
            dict set want in_${n}_scale "overlay set in_${n}_scale -show 1 -mode line -fade 0 -size [f [expr {0.02 * $B}]]\
 -color {0.6 0.65 0.75 0.4} -points {[f [expr {$cx - $R}]] [f $cy] [f [expr {$cx + $R}]] [f $cy]}"
            dict set want in_${n}_dot "overlay set in_${n}_dot -show 1 -size [f [expr {0.14 * $B}]] -color {[rgba $rgb 0.95]}\
 -points {[f [expr {$cx + max(-1.0, min(1.0, $v / $E)) * $R}]] [f $cy]}"
        }
        dir8 {
            set d [lindex $vals 0]
            dict set want in_${n}_dot "overlay set in_${n}_dot -show 1 -size [f [expr {0.1 * $B}]] -color {[rgba $rgb 0.6]}\
 -points {[f $cx] [f $cy]}"
            # 0 up, clockwise by 45 degrees; -1 centred
            if {[string is integer -strict $d] && $d >= 0 && $d <= 7} {
                set th [expr {(90 - 45 * $d) * 0.017453292519943295}]
                set tx [expr {$cx + $R * cos($th)}]; set ty [expr {$cy + $R * sin($th)}]
                dict set want in_${n}_arrow "overlay set in_${n}_arrow -show 1 -mode line -fade 0 -size [f [expr {0.07 * $B}]]\
 -color {[rgba $rgb 0.95]} -points {[f $cx] [f $cy] [f $tx] [f $ty]}"
                dict set want in_${n}_tip "overlay set in_${n}_tip -show 1 -size [f [expr {0.16 * $B}]] -color {[rgba $rgb 0.95]}\
 -points {[f $tx] [f $ty]}"
            }
        }
        buttons {
            set p [lindex $vals 0]
            set on [expr {[num $p] && $p != 0}]
            dict set want in_${n}_dot "overlay set in_${n}_dot -show 1 -size [f [expr {0.6 * $w}]] -color {[rgba $rgb [expr {$on ? 0.95 : 0.15}]]}\
 -points {[f $cx] [f $cy]}"
        }
    }
}
