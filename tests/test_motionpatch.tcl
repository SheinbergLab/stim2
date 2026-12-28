# test_motionpatch.tcl -- the random-dot patch (`motionpatch`), inside a
# headless stim2 at 120 Hz (step mode, so no real time passes):
#
#     stim2 --headless -w 320 -h 180 -r 120 --port-base 5710 -f /abs/path/tests/test_motionpatch.tcl
#
# Checks, on the frames drawn and in the module's own dot log: the redraw
# that first shows a patch already has its dots spread out; speed is in the
# parent's units whichever of patch and metagroup is scaled; the first step
# is one frame of this display; the mean lifetime; resampleCoherence keeps
# the exact count and changes the set; dotSeed repeats a pattern, tickUs is
# the frame's whole microsecond; a mask
# mode with no texture ignores other objects' textures; the colours of
# samplermaskmode 3; a rotated strip mask; noise direction leaves the
# patch's own direction alone; patches can be deleted.
#
# MOTIONPATCH_LIB=/path/to/motionpatch.dylib in the environment tests that
# build of the module instead of the installed one.
# Prints OK/FAIL lines and exits non-zero on any failure.

set ::log {}
proc note { s } { lappend ::log $s }
proc ck { label cond } { note "[expr {$cond ? {OK  } : {FAIL}}] $label" }
proc finish {} {
    puts [join $::log \n]
    set nf [llength [lsearch -all $::log FAIL*]]
    puts "[expr {[llength $::log] - $nf}] ok, $nf FAIL"
    exit [expr {$nf > 0}]
}
proc near { a b {tol 1e-4} } { expr {abs($a - $b) <= $tol} }

if {[info exists ::env(MOTIONPATCH_LIB)]} { load $::env(MOTIONPATCH_LIB) Motionpatch }

set W [screen_set WinWidth]; set H [screen_set WinHeight]
# square pixels, whatever ~/.config/stim2 says about the monitor
screen_set ScreenWidthCm 32; screen_set ScreenHeightCm [expr {32.0 * $H / $W}]; screen_config
set ::t 5000.0
set ::size [expr {1.8 * [screen_set HalfScreenDegreeY]}]  ;# patch, deg

proc grabbed { w h bytes sc } { set ::grab $bytes }
# the next frame, dt ms on
proc step { {dt 8.0} } {
    set ::t [expr {$::t + $dt}]
    frameGrab -alpha grabbed
    stepFrame $::t
}
# lit pixels of the last frame as {x y r g b}, from the screen's centre, y up
proc lit {} {
    set out {}
    binary scan $::grab cu* v
    set i 0
    foreach {r g b a} $v {
        if {$r + $g + $b > 150} {
            lappend out [list [expr {$i % $::W - $::W/2.0 + 0.5}] \
                             [expr {$::H/2.0 - 0.5 - $i / $::W}] $r $g $b]
        }
        incr i
    }
    return $out
}
proc fresh {} { glistInit 1; resetObjList; setBackground 0 0 0 }
proc show { args } {
    foreach o $args { glistAddObject $o 0 }
    glistSetDynamic 0 1; glistSetCurGroup 0; glistSetVisible 1; redraw
}
# one white patch, scaled itself
proc patch { n speed life } {
    set o [motionpatch $n $speed $life]
    scaleObj $o $::size $::size
    motionpatch_pointsize $o 2
    return $o
}
proc col { g c } { dl_tcllist $g:$c }

stepMode 1 5000
proc texture { a } {
    dl_local pix [dl_char [dl_replicate [dl_ilist 255 255 255 $a] 16]]
    shaderImageID [shaderImageCreate $pix 4 4 nearest]
}

# --- the first redraw --------------------------------------------------------
fresh
set o [patch 300 0.0 -1]; motionpatch_masktype $o 1
show $o
step; set n1 [llength [lit]]; set p1 [lit]
step; set n2 [llength [lit]]
ck "first redraw shows the dots spread out ($n1 lit px, then $n2)" [expr {$n2 > 200 && $n1 == $n2}]
ck "first redraw applies the circular mask" [expr {[llength $p1] > 200 && ![llength [lmap p $p1 {
    if {hypot([lindex $p 0], [lindex $p 1]) < 0.45*$H + 3} continue; set p}]]}]

# --- speed and the first step ------------------------------------------------
foreach {which patch_s mg_s speed} {patch 4 1 3.0 metagroup 1 4 0.75} {
    fresh
    set o [motionpatch 200 $speed -1]; scaleObj $o $patch_s $patch_s
    set mg [metagroup]; metagroupAdd $mg $o; scaleObj $mg $mg_s $mg_s
    motionpatch_logBegin $o 20
    show $mg
    step; for {set i 0} {$i < 11} {incr i} { step 10.0 }
    motionpatch_logExport $o lg
    set x0 [col lg dot_x:1]; set x1 [col lg dot_x:10]
    set v {}
    foreach a $x0 b $x1 { set d [expr {$b - $a}]; if {$d < 0} { set d [expr {$d + 1}] }; lappend v $d }
    set dva [expr {[lindex [lsort -real $v] 100] * 4 / 0.09}]
    ck "[format %.3f $dva] deg/s for 3 asked, with the $which scaled" [near $dva 3.0 0.01]
    ck "first step is one frame of this display ([format %.5f [lindex [col lg dt] 0]] s)" \
        [near [lindex [col lg dt] 0] [expr {[screen_set FrameDuration]/1000.0}] 1e-5]
}

# --- lifetime ----------------------------------------------------------------
fresh
set o [patch 4000 0.0 0.1]; motionpatch_logBegin $o 101
show $o; step
for {set i 0} {$i < 101} {incr i} { step 8.0 }
motionpatch_logExport $o lg
set moved 0
for {set f 1} {$f < 101} {incr f} {
    incr moved [dl_sum [dl_noteq lg:dot_x:$f lg:dot_x:[expr {$f-1}]]]
}
set life [expr {4000 * 0.8 / $moved}]
ck "mean lifetime [format %.4f $life] s for 0.1 asked" [near $life 0.1 0.003]

# --- coherence ---------------------------------------------------------------
fresh
set o [patch 200 0.1 0.5]; motionpatch_coherence $o 0.3
show $o; step
set counts {}; set sets {}
for {set i 0} {$i < 20} {incr i} {
    motionpatch_resampleCoherence $o
    motionpatch_logBegin $o 1; step; motionpatch_logExport $o lg
    lappend counts [dl_sum lg:dot_coherent:0]; lappend sets [col lg dot_coherent:0]
}
ck "resampleCoherence: 60 of 200 coherent every time ([lsort -unique $counts])" [expr {[lsort -unique $counts] eq "60"}]
ck "resampleCoherence: a different set each time" [expr {[llength [lsort -unique $sets]] == 20}]

# --- seeds -------------------------------------------------------------------
if {[info commands motionpatch_dotSeed] eq ""} { ck "motionpatch_dotSeed exists" 0 } else {
    proc run { {seed {}} } {
        fresh
        set o [patch 200 0.4 0.05]
        set other [patch 50 0.4 0.05]
        if {$seed ne ""} { motionpatch_dotSeed $o $seed }
        motionpatch_directionjitter $o 0.2; motionpatch_coherence $o 0.5
        motionpatch_logBegin $o 15; show $o $other
        for {set i 0} {$i < 16} {incr i} { step 8.0 }
        motionpatch_logExport $o lg
        set ::seed [motionpatch_dotSeed $o]
        ck "the log carries the seed" [expr {[col lg dot_seed] == $::seed}]
        ck "the log carries the version" [expr {[col lg dot_version] == [motionpatch_dotVersion]}]
        list [lmap f {0 7 14} { col lg dot_x:$f }] [col lg dot_theta:14] [col lg dot_coherent:14]
    }
    set a [run]; set s $::seed; set b [run]
    ck "new patches get different dots" [expr {$a ne $b && $s != $::seed}]
    ck "the seed read back repeats the pattern, respawns included" [expr {[run $s] eq $a}]
    ck "a bad seed is refused" [expr {[catch {motionpatch_dotSeed $o -1}] && [catch {motionpatch_dotSeed $o x}]}]
    # tickUs is the stepped clock in whole us, whichever way it rounds
    set t0 [expr {wide([dict get [stepMode] clock]) * 1000 + 1000}]; set off 0
    for {set i 0} {$i < 3000} {incr i} {
        set us [expr {$t0 + $i * 1237}]
        stepClock [expr {$us / 1000.0}]
        if {[motionpatch_tickUs] != $us} { incr off }
    }
    set ::t [expr {$us / 1000.0}]
    ck "tickUs is the stepped time in whole us" [expr {$off == 0}]
}

# --- textures ----------------------------------------------------------------
fresh; shaderImageReset
set clear [texture 0]; set opaque [texture 255]
set a [patch 300 0 -1]; motionpatch_setSampler $a $clear 0; motionpatch_samplermaskmode $a 1
set b [patch 300 0 -1]; motionpatch_samplermaskmode $b 1
show $a $b; step; step
ck "mask mode with no texture: not another patch's ([llength [lit]] lit px)" [expr {[llength [lit]] > 200}]
motionpatch_setSampler $a; step
ck "setSampler with no texture goes back to none" [expr {[llength [lit]] > 1200}]

fresh
set o [patch 1500 0 -1]; motionpatch_setSampler $o $opaque 0
motionpatch_samplermaskmode $o 3; motionpatch_maskscale $o 0.5
motionpatch_color $o 1 0 0; motionpatch_color2 $o 0 1 0
show $o; step; step
set bad 0; set nin 0; set nout 0
set half [expr {0.25 * 0.9 * $H}]
foreach p [lit] {
    lassign $p x y r g
    set d [expr {max(abs($x), abs($y))}]
    if {$d < $half - 2} { incr nin; if {!$g || $r} { incr bad } }
    if {$d > $half + 2} { incr nout; if {!$r || $g} { incr bad } }
}
ck "mode 3: color2 inside ($nin px), color outside ($nout px)" [expr {$bad == 0 && $nin > 100 && $nout > 100}]

# a 0.8 x 0.2 strip, turned: rotation keeps its shape, positive is clockwise
foreach deg {0 45 90} {
    fresh
    set o [patch 4000 0 -1]; motionpatch_setSampler $o $opaque 0
    motionpatch_samplermaskmode $o 1; motionpatch_maskscale $o 0.8 0.2
    set th [expr {$deg * acos(-1) / 180}]
    motionpatch_maskrotation $o $th
    show $o; step; step
    set ma 0; set mb 0
    foreach p [lit] {
        lassign $p x y
        # along and across a strip turned clockwise by th
        set ma [expr {max($ma, abs($x*cos($th) - $y*sin($th)))}]
        set mb [expr {max($mb, abs($x*sin($th) + $y*cos($th)))}]
    }
    set px [expr {0.9 * $H}]
    ck "strip at $deg: half length [format %.0f $ma] (want [format %.0f [expr {.4*$px}]]), half width [format %.0f $mb] (want [format %.0f [expr {.1*$px}]])" \
        [expr {[near $ma [expr {0.4*$px}] 4] && [near $mb [expr {0.1*$px}] 3]}]
}

# --- noise direction ---------------------------------------------------------
fresh
set o [patch 200 0.5 0.2]; motionpatch_direction $o 1.0
motionpatch_useNoiseDirection $o 1 2.0; motionpatch_logBegin $o 5
show $o; for {set i 0} {$i < 6} {incr i} { step }
motionpatch_logExport $o lg
ck "noise mode leaves the patch's direction alone" [near [lindex [col lg direction] end] 1.0]
set y0 [col lg dot_y:3]; set y1 [col lg dot_y:4]; set x0 [col lg dot_x:3]; set x1 [col lg dot_x:4]
set angs {}
foreach a $x0 b $x1 c $y0 d $y1 { if {hypot($b-$a,$d-$c) < 0.05} { lappend angs [format %.1f [expr {atan2($d-$c,$b-$a)}]] } }
ck "noise mode still varies direction over the patch" [expr {[llength [lsort -unique $angs]] > 5}]

# --- deletion ----------------------------------------------------------------
for {set i 0} {$i < 200} {incr i} { resetObjList; motionpatch 100 1 1 }
fresh; set o [patch 300 0 -1]; show $o; step
ck "200 patches made and deleted; drawing still works" [expr {[llength [lit]] > 200}]
finish
