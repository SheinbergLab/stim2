#!/usr/bin/env tclsh
# test_stimess.tcl -- unit test for the stimess package (modules/stimess-1.3.tm)
# under plain tclsh, with no stim2 and no dserv:
#
#     tclsh tests/test_stimess.tcl
#
# The qpcs dsStim* procs are stubbed as recorders and stim2's render-thread
# dispatch is imitated exactly: stim2 runs Tcl_VarEval(cmd, " {*}", line),
# i.e. the script "$::dsCmds(name) {*}<line>" where <line> is dserv's
# "<name> <type> <timestamp> <length> {<value>}".
#
# Prints OK/FAIL lines and a summary; exits non-zero on any failure.

set here [file dirname [file normalize [info script]]]
set pkg  [file join $here .. modules stimess-1.3.tm]

set ::fails 0
set ::passes 0
# The live prelude points `puts` at dserv (the recorder below), so the
# report goes through the original command once that rename has happened.
proc report {s} {
    if {[info commands _puts] ne ""} { _puts $s } else { puts $s }
}
proc check {name cond {detail ""}} {
    if {$cond} {
        incr ::passes
        report "OK   $name"
    } else {
        incr ::fails
        report "FAIL $name  $detail"
    }
}

# ---- qpcs stubs -------------------------------------------------------------
namespace eval qpcs {
    variable added {}
    variable removed {}
    variable unregistered 0
    variable fail_next 0
    proc dsStimAddMatch {server pattern {every 1} {port 4620}} {
        variable added; variable fail_next
        if {$fail_next} { set fail_next 0; error "connection refused" }
        lappend added [list $server $pattern]
        return 1
    }
    proc dsStimRemoveMatch {server pattern {port 4620}} {
        variable removed
        lappend removed [list $server $pattern]
        return 1
    }
    proc dsStimUnregister {server {port 4620}} {
        variable unregistered
        incr unregistered
        return 1
    }
    # %get: what dserv holds now, as dserv replies ("1 <line>", or "-1 "
    # when there is no such datapoint). `current` is that store.
    variable current {}
    variable got {}
    variable get_fails 0
    proc dsGet {server var} {
        variable current; variable got; variable get_fails
        lappend got [list $server $var]
        if {$get_fails} { set get_fails 0; error "connection refused" }
        if {[dict exists $current $var]} { return [dict get $current $var] }
        return "-1 "
    }
}

# What stim2's processDSCommands does for one arriving datapoint line
set ::arrivals 0   ;# lines delivered to a stim::dispatch entry
proc arrive {name value {type 1} {ts 1729000000000000}} {
    set line "$name $type $ts [string length $value] {$value}"
    set ::dsVals($name) $line
    if {[info exists ::dsCmds($name)]} {
        if {[string match "::stim::dispatch *" $::dsCmds($name)]} { incr ::arrivals }
        eval "$::dsCmds($name) {*}$line"
    }
}

# a numeric datapoint as dserv sends it: the raw array base64-encoded,
# word 3 its byte length (Datapoint.c dpoint_to_string)
proc arrive_bin {name type fmt nums {ts 1729000000000000}} {
    set bytes [binary format $fmt $nums]
    set line "$name $type $ts [string length $bytes] {[binary encode base64 $bytes]}"
    set ::dsVals($name) $line
    if {[info exists ::dsCmds($name)]} {
        if {[string match "::stim::dispatch *" $::dsCmds($name)]} { incr ::arrivals }
        eval "$::dsCmds($name) {*}$line"
    }
}
proc near {a b} { expr {abs($a - $b) < 1e-6} }

source $pkg
check "package provide" [expr {[package present stimess] eq "1.3"}]

# ---- bind without dservhost: recorded, not matched -------------------------
unset -nocomplain ::dservhost
set r [stim::bind ess/dial/pointer {x y show band}]
check "bind without ::dservhost returns 0" [expr {$r == 0}] "got $r"
check "  binding recorded anyway" \
    [expr {[llength [stim::bindings]] == 1}]
check "  no match sent" [expr {[llength $qpcs::added] == 0}]
check "  dispatcher installed" [info exists ::dsCmds(ess/dial/pointer)]
arrive ess/dial/pointer "1,2,1,0"
check "  dispatch works unmatched" [expr {[stim::get ess/dial/pointer x] == 1}]
stim::unbind_all
check "  unbind_all after unmatched bind removes nothing server-side" \
    [expr {[llength $qpcs::removed] == 0}]
check "  dsCmds cleared" [expr {![info exists ::dsCmds(ess/dial/pointer)]}]

# ---- bind with dservhost: pointer-style stream -----------------------------
set ::dservhost 127.0.0.1
set ::dsCmds(unrelated/thing) some_other_proc   ;# must survive unbind_all

set r [stim::bind ess/dial/pointer {x y show band}]
check "bind with ::dservhost returns 1" [expr {$r == 1}] "got $r"
check "  dsStimAddMatch called with host and name" \
    [expr {$qpcs::added eq [list [list 127.0.0.1 ess/dial/pointer]]}] \
    "got $qpcs::added"
check "  ::dsCmds set" [info exists ::dsCmds(ess/dial/pointer)]
check "  get before arrival is empty" \
    [expr {[stim::get ess/dial/pointer x] eq ""}]
check "  count starts at 0" [expr {[stim::count ess/dial/pointer] == 0}]
check "  dict form has all fields empty" \
    [expr {[stim::get ess/dial/pointer] eq {x {} y {} show {} band {}}}] \
    "got {[stim::get ess/dial/pointer]}"

arrive ess/dial/pointer "3.5,-2.25,1,0"
check "pointer line: x" [expr {[stim::get ess/dial/pointer x] eq "3.5"}]
check "pointer line: y" [expr {[stim::get ess/dial/pointer y] eq "-2.25"}]
check "pointer line: show" [expr {[stim::get ess/dial/pointer show] eq "1"}]
check "pointer line: band" [expr {[stim::get ess/dial/pointer band] eq "0"}]
check "pointer line: dict" \
    [expr {[stim::get ess/dial/pointer] eq {x 3.5 y -2.25 show 1 band 0}}]
check "count after one arrival" [expr {[stim::count ess/dial/pointer] == 1}]
check "dispatch_count counts the earlier unmatched arrival too" \
    [expr {[stim::dispatch_count] == 2 && [stim::dispatch_count] == $::arrivals}] \
    "got [stim::dispatch_count]"
check "::dsVals still holds the raw line" \
    [string match "ess/dial/pointer 1 * {3.5,-2.25,1,0}" $::dsVals(ess/dial/pointer)]

arrive ess/dial/pointer "0,0,0,1"
check "latest mode overwrites" \
    [expr {[stim::get ess/dial/pointer] eq {x 0 y 0 show 0 band 1}}]
check "count 2" [expr {[stim::count ess/dial/pointer] == 2}]

# fewer parts than fields -> trailing fields empty; extra parts dropped
arrive ess/dial/pointer "7,8"
check "short value: present fields set" \
    [expr {[stim::get ess/dial/pointer x] eq "7" && [stim::get ess/dial/pointer y] eq "8"}]
check "short value: missing fields empty" \
    [expr {[stim::get ess/dial/pointer show] eq "" && [stim::get ess/dial/pointer band] eq ""}]
arrive ess/dial/pointer "1,2,3,4,5,6"
check "long value: extras dropped" \
    [expr {[stim::get ess/dial/pointer] eq {x 1 y 2 show 3 band 4}}]

# ---- error cases ----------------------------------------------------------
check "get unbound name errors" \
    [catch {stim::get nope/nothing x}]
check "get unknown field errors" \
    [catch {stim::get ess/dial/pointer nope}]
check "count unbound errors" [catch {stim::count nope/nothing}]
check "errors unbound errors" [catch {stim::errors nope/nothing}]
check "bind event without handler errors" \
    [catch {stim::bind ess/x {a b} -mode event}]
check "bind bad mode errors" [catch {stim::bind ess/x {a b} -mode sometimes}]
check "bind unknown option errors" [catch {stim::bind ess/x {a b} -bogus 1}]
check "bind odd options errors" [catch {stim::bind ess/x {a b} -mode}]
check "bind empty fields errors" [catch {stim::bind ess/x {}}]
check "bad binds left no trace" \
    [expr {[llength [stim::bindings]] == 1 && ![info exists ::dsCmds(ess/x)]}]

# ---- single field: whole value unsplit --------------------------------------
stim::bind ess/status/text {text}
arrive ess/status/text "hello, world, with, commas"
check "single field keeps commas" \
    [expr {[stim::get ess/status/text text] eq "hello, world, with, commas"}]
check "single field dict" \
    [expr {[stim::get ess/status/text] eq {text {hello, world, with, commas}}}]

# ---- custom separator -------------------------------------------------------
stim::bind ess/pair {a b} -sep :
arrive ess/pair "left:right,with,commas"
check "custom -sep" \
    [expr {[stim::get ess/pair] eq {a left b right,with,commas}}]

# ---- event mode -------------------------------------------------------------
set ::seen {}
proc on_touch {x y type} { lappend ::seen [list $x $y $type] }
stim::bind ess/touch/event {x y type} -mode event -handler on_touch
arrive ess/touch/event "10,20,0"
arrive ess/touch/event "11,21,2"
check "event handler called once per arrival with field values" \
    [expr {$::seen eq {{10 20 0} {11 21 2}}}] "got {$::seen}"
check "event mode also stores latest" \
    [expr {[stim::get ess/touch/event] eq {x 11 y 21 type 2}}]
check "event count" [expr {[stim::count ess/touch/event] == 2}]
check "no handler errors" [expr {[stim::errors ess/touch/event] == 0}]

# command-prefix handler, single field
set ::words {}
proc on_word {tag w} { lappend ::words $tag $w }
stim::bind ess/word {w} -mode event -handler [list on_word T]
arrive ess/word "spoken, words"
check "handler may be a command prefix; single field unsplit" \
    [expr {$::words eq {T {spoken, words}}}] "got {$::words}"

# handler runs at global level
proc on_glob {a b} { set ::glob_level [info level] ; set ::glob_args [list $a $b] }
stim::bind ess/glob {a b} -mode event -handler on_glob
arrive ess/glob "p,q"
check "handler called from level 0" [expr {$::glob_level == 1}] "level $::glob_level"
check "handler args" [expr {$::glob_args eq {p q}}]

# ---- handler errors are swallowed and counted -------------------------------
proc bad_handler {args} { error "boom: $args" }
stim::bind ess/bad {a b} -mode event -handler bad_handler
set rc [catch {arrive ess/bad "1,2"} err]
check "handler error does not propagate" [expr {$rc == 0}] "got $err"
arrive ess/bad "3,4"
check "handler errors counted" [expr {[stim::errors ess/bad] == 2}]
check "last_error kept" [expr {[stim::last_error ess/bad] eq "boom: 3 4"}] \
    "got {[stim::last_error ess/bad]}"
check "value still stored despite handler error" \
    [expr {[stim::get ess/bad] eq {a 3 b 4}}]
check "arrivals still counted" [expr {[stim::count ess/bad] == 2}]
set rc [catch {arrive ess/bad "5,6"} err]
check "nonexistent handler proc also swallowed" [expr {$rc == 0}]

# ---- dispatch_count counts every dispatched arrival ------------------------
check "dispatch_count == lines delivered to stim::dispatch" \
    [expr {[stim::dispatch_count] == $::arrivals}] \
    "[stim::dispatch_count] vs $::arrivals"
set total 0
foreach b [stim::bindings] { incr total [stim::count [dict get $b name]] }
check "dispatch_count == sum of live counts + the one unbound arrival" \
    [expr {[stim::dispatch_count] == $total + 1}] \
    "[stim::dispatch_count] vs $total + 1"

# ---- numeric datapoints: decoded by type, never split on -sep ---------------
stim::bind slider/position {x y}
arrive_bin slider/position 2 r* {0.25 -0.75}
check "float pair: x" [near [stim::get slider/position x] 0.25] "got [stim::get slider/position]"
check "float pair: y" [near [stim::get slider/position y] -0.75]
# inject takes the same wire form (what the replay now sends)
stim::inject slider/position [binary encode base64 [binary format r2 {0.5 0.125}]] 2
check "float pair through inject" \
    [expr {[stim::get slider/position] eq {x 0.5 y 0.125}}] "got [stim::get slider/position]"
arrive_bin slider/position 2 r* {1.5}
check "short float array: missing field empty" \
    [expr {[near [stim::get slider/position x] 1.5] && [stim::get slider/position y] eq ""}]
set e0 [stim::errors slider/position]
stim::inject slider/position "0.5 0.25" 2
check "numeric type given text: an error, not a reading" \
    [expr {[stim::errors slider/position] == $e0 + 1 && [near [stim::get slider/position x] 1.5]}] \
    "errors [stim::errors slider/position], got [stim::get slider/position]"
check "  last_error says why" [string match "*not base64*" [stim::last_error slider/position]]
stim::bind dpd/v {d} -sep ,
arrive_bin dpd/v 3 q* {1.0 2.0 3.0}
check "doubles, one field: the whole list" \
    [expr {[stim::get dpd/v d] eq {1.0 2.0 3.0}}] "got [stim::get dpd/v d]"
stim::bind mt/ev {x y type} -sep ,
arrive_bin mt/ev 4 s* {159 87 0}
check "shorts, -sep ignored" [expr {[stim::get mt/ev] eq {x 159 y 87 type 0}}] "got [stim::get mt/ev]"
stim::bind ints/i {a b}
arrive_bin ints/i 5 i* {-3 40000}
check "ints" [expr {[stim::get ints/i] eq {a -3 b 40000}}]
stim::bind ints/w {a}
arrive_bin ints/w 16 w* {1793000000000000}
check "int64" [expr {[stim::get ints/w a] eq "1793000000000000"}]
stim::bind blob/b {v}
arrive_bin blob/b 0 cu* {1 2 3}
check "byte blobs stay base64" [expr {[stim::get blob/b v] eq "AQID"}] "got [stim::get blob/b v]"
set ::seen_n {}
proc on_pos {x y} { lappend ::seen_n [format %.2f,%.2f $x $y] }
stim::bind slider/ev {x y} -mode event -handler on_pos
arrive_bin slider/ev 2 r* {0.5 -0.5}
check "numeric event handler gets one arg per number" [expr {$::seen_n eq {0.50,-0.50}}] "got $::seen_n"
foreach n {slider/position dpd/v mt/ev ints/i ints/w blob/b slider/ev} { stim::unbind $n }

# ---- rebind resets ----------------------------------------------------------
set r [stim::bind ess/dial/pointer {x y show band}]
check "rebind returns 1" [expr {$r == 1}]
check "rebind resets count" [expr {[stim::count ess/dial/pointer] == 0}]
check "rebind clears values" [expr {[stim::get ess/dial/pointer x] eq ""}]
check "rebind keeps one table entry" \
    [expr {[llength [lsearch -all -inline -index 1 [stim::bindings] ess/dial/pointer]] == 1}]
check "rebind keeps bind order" \
    [expr {[dict get [lindex [stim::bindings] 0] name] eq "ess/dial/pointer"}]

# ---- dsStimAddMatch failure: recorded, returns 0 ----------------------------
set qpcs::fail_next 1
set r [stim::bind ess/flaky {v}]
check "AddMatch failure returns 0" [expr {$r == 0}] "got $r"
check "  but binding recorded" \
    [expr {[lsearch -index 1 [stim::bindings] ess/flaky] >= 0}]
arrive ess/flaky "ok"
check "  and dispatches" [expr {[stim::get ess/flaky v] eq "ok"}]
set n_removed_before [llength $qpcs::removed]
stim::unbind ess/flaky
check "  unbind of unregistered name sends no RemoveMatch" \
    [expr {[llength $qpcs::removed] == $n_removed_before}]

# ---- starting value (1.3): a latest binding reads dserv's current value ----
# A value dserv published before the bind (slider/full_scale, set once at
# calibration) never arrives through the match; bind reads it with %get.
proc reply {name type value {ts 1797292600502299}} {
    return "1 $name $type $ts [string length $value] {$value}"
}
proc reply_bin {name type fmt nums {ts 1797292600502299}} {
    set bytes [binary format $fmt $nums]
    return "1 $name $type $ts [string length $bytes] {[binary encode base64 $bytes]}"
}
set qpcs::current [dict create \
    slider/full_scale [reply slider/full_scale 1 9.4163992] \
    slider/position   [reply_bin slider/position 2 r* {1.5 -2.0}] \
    ess/seeded/ptr    [reply ess/seeded/ptr 1 3,4,1,0] \
    ess/seeded/ev     [reply ess/seeded/ev 1 7,8] \
    ess/seeded/short  "1 ess/seeded/short 1"]
set qpcs::got {}
set dc_before [stim::dispatch_count]

set r [stim::bind slider/full_scale {v}]
check "seed: bind still returns 1" [expr {$r == 1}] "got $r"
check "seed: %get asked of ::dservhost for the name" \
    [expr {$qpcs::got eq {{127.0.0.1 slider/full_scale}}}] "got $qpcs::got"
check "seed: a value published before the bind reads back" \
    [expr {[stim::get slider/full_scale v] eq "9.4163992"}] \
    "got [stim::get slider/full_scale v]"
check "seed: not counted as an arrival" [expr {[stim::count slider/full_scale] == 0}]
check "seed: dispatch_count unchanged" [expr {[stim::dispatch_count] == $dc_before}]
check "seed: ::dsVals holds the line a subscription would" \
    [expr {$::dsVals(slider/full_scale) eq {slider/full_scale 1 1797292600502299 9 9.4163992}}] \
    "got $::dsVals(slider/full_scale)"

stim::bind slider/position {x y}
check "seed: a numeric value is decoded" \
    [expr {[near [stim::get slider/position x] 1.5] && [near [stim::get slider/position y] -2.0]}] \
    "got [stim::get slider/position]"

stim::bind ess/seeded/ptr {x y show band}
check "seed: a text value is split on -sep" \
    [expr {[stim::get ess/seeded/ptr] eq {x 3 y 4 show 1 band 0}}] "got [stim::get ess/seeded/ptr]"
arrive ess/seeded/ptr "5,6,0,0"
check "seed: the next arrival replaces it, and counts" \
    [expr {[stim::get ess/seeded/ptr x] eq "5" && [stim::count ess/seeded/ptr] == 1}]

stim::bind ess/seeded/none {v}
check "seed: no such datapoint leaves the field empty" \
    [expr {[stim::get ess/seeded/none v] eq "" && [stim::errors ess/seeded/none] == 0}]
stim::bind ess/seeded/short {v}
check "seed: a malformed reply is ignored" [expr {[stim::get ess/seeded/short v] eq ""}]
set qpcs::get_fails 1
set r [stim::bind ess/seeded/down {v}]
check "seed: a failed read is silent and bind returns 1" \
    [expr {$r == 1 && [stim::get ess/seeded/down v] eq ""}]

set ::seen_ev {}
proc on_seeded_ev {a b} { lappend ::seen_ev $a $b }
set qpcs::got {}
stim::bind ess/seeded/ev {a b} -mode event -handler on_seeded_ev
check "seed: an event binding is not read" [expr {$qpcs::got eq {}}] "got $qpcs::got"
check "  and its handler does not run on a stale value" [expr {$::seen_ev eq {}}]
check "  and its fields stay empty" [expr {[stim::get ess/seeded/ev a] eq ""}]

set qpcs::got {}
set qpcs::fail_next 1
stim::bind ess/seeded/nomatch {v}
check "seed: no read when the match failed" [expr {$qpcs::got eq {}}] "got $qpcs::got"
set host_was $::dservhost
unset ::dservhost
stim::bind ess/seeded/nohost {v}
set ::dservhost $host_was
check "seed: no read without ::dservhost" [expr {$qpcs::got eq {}}] "got $qpcs::got"

foreach n {slider/full_scale slider/position ess/seeded/ptr ess/seeded/none ess/seeded/short
           ess/seeded/down ess/seeded/ev ess/seeded/nomatch ess/seeded/nohost} {
    stim::unbind $n
}
set qpcs::current {}

# ---- bindings table ---------------------------------------------------------
set b0 [lindex [stim::bindings] 0]
check "bindings dict has name fields mode sep" \
    [expr {[lsort [dict keys $b0]] eq {fields mode name sep}}]
check "bindings entry for pointer" \
    [expr {$b0 eq {name ess/dial/pointer fields {x y show band} mode latest sep ,}}] \
    "got {$b0}"
set bt [lsearch -inline -index 1 [stim::bindings] ess/touch/event]
check "bindings entry for event stream" \
    [expr {[dict get $bt mode] eq "event" && [dict get $bt fields] eq {x y type}}]

# ---- bindings_json ----------------------------------------------------------
# a name and field that need escaping
stim::bind {ess/we"ird\name} [list plain "tab\there" "é"]

set js [stim::bindings_json]
check "json starts with package tag" \
    [string match {\{"package":"stimess 1.1","bindings":\[*\]\}} $js] "got $js"
check "json is pure ASCII" [regexp {^[\x20-\x7e]*$} $js]
check "json escapes quote and backslash" \
    [expr {[string first {"name":"ess/we\"ird\\name"} $js] >= 0}] "got $js"
# needles spelled with "\\": Tcl 9.1 substitutes \uXXXX even inside braces
check "json escapes control and non-ASCII chars" \
    [expr {[string first "\"tab\\there\"" $js] >= 0 && [string first "\"\\u00e9\"" $js] >= 0}] \
    "got $js"

proc json_check {js} {
    # Validate with python's strict parser when available; the structural
    # checks above still run without it.
    set py [auto_execok python3]
    if {$py eq ""} { return skip }
    set script {
import json, sys
d = json.loads(sys.stdin.read())
assert d["package"] == "stimess 1.1"
assert isinstance(d["bindings"], list)
for b in d["bindings"]:
    assert set(b) == {"name", "fields", "mode", "sep"}
    assert isinstance(b["fields"], list) and all(isinstance(f, str) for f in b["fields"])
    assert b["mode"] in ("latest", "event")
# echo back the escaped entry, one item per line, so Tcl can compare the
# decoded strings (one field holds a tab, so no tab separator)
w = [b for b in d["bindings"] if b["name"] == 'ess/we"ird\\name']
print(len(d["bindings"]), len(w), *(w[0]["fields"] if w else []), sep="\n")
    }
    set f [file join [file dirname [file normalize [info script]]] .json_check.py]
    set fd [open $f w]; puts $fd $script; close $fd
    set rc [catch {exec {*}$py -I $f << $js} out]
    file delete $f
    if {$rc} { return [list fail $out] }
    return [list ok $out]
}

lassign [json_check $js] st out
if {$st eq "skip"} {
    puts "SKIP python3 JSON validation (python3 not found)"
} else {
    check "python json.loads accepts bindings_json" [expr {$st eq "ok"}] $out
    if {$st eq "ok"} {
        set exp [list [llength [stim::bindings]] 1 plain "tab\there" "é"]
        check "  decoded escaped name/fields round-trip" \
            [expr {[split $out \n] eq $exp}] "got {$out}"
    }
}

# ---- unbind_all -------------------------------------------------------------
set names {}
foreach b [stim::bindings] { lappend names [dict get $b name] }
set qpcs::removed {}
stim::unbind_all
check "unbind_all empties the table" [expr {[llength [stim::bindings]] == 0}]
set removed_names {}
foreach r $qpcs::removed { lappend removed_names [lindex $r 1] }
check "unbind_all sends RemoveMatch for each registered name" \
    [expr {[lsort $removed_names] eq [lsort $names]}] \
    "removed {$removed_names} expected {$names}"
check "unbind_all never calls dsStimUnregister (would drop the whole client)" \
    [expr {$qpcs::unregistered == 0}]
set leftover {}
foreach n $names { if {[info exists ::dsCmds($n)]} { lappend leftover $n } }
check "unbind_all drops our ::dsCmds entries" [expr {$leftover eq {}}] "left {$leftover}"
check "unbind_all leaves unrelated ::dsCmds alone" \
    [expr {[info exists ::dsCmds(unrelated/thing)] && $::dsCmds(unrelated/thing) eq "some_other_proc"}]
check "bindings_json empty table" \
    [expr {[stim::bindings_json] eq {{"package":"stimess 1.1","bindings":[]}}}] \
    "got [stim::bindings_json]"
lassign [json_check [stim::bindings_json]] st out
if {$st ne "skip"} { check "python accepts empty table" [expr {$st eq "ok"}] $out }
check "get after unbind errors" [catch {stim::get ess/dial/pointer x}]
check "unbind of unknown name returns 0" [expr {[stim::unbind nope] == 0}]
check "dispatch_count persists across unbind_all" [expr {[stim::dispatch_count] > 0}]

# a late datapoint for an unbound name whose dsCmds entry someone kept must
# not throw either
set ::dsCmds(ess/dial/pointer) [list ::stim::dispatch ess/dial/pointer]
set rc [catch {arrive ess/dial/pointer "1,2,3,4"} err]
check "stale dispatcher entry is a no-op" [expr {$rc == 0}] "got $err"
unset ::dsCmds(ess/dial/pointer)

# a script that replaced our dsCmds entry keeps it through unbind
stim::bind ess/mine {a}
set ::dsCmds(ess/mine) their_proc
stim::unbind ess/mine
check "unbind leaves a foreign ::dsCmds entry for our name alone" \
    [expr {[info exists ::dsCmds(ess/mine)] && $::dsCmds(ess/mine) eq "their_proc"}]
unset ::dsCmds(ess/mine)

# ---- the prelude, playback form --------------------------------------------
# A replay installs this instead of the rig's plumbing: no server, no socket,
# the same global commands defined as no-ops, bindings recorded silently,
# datapoints delivered by stim::inject.
set ::dservhost 10.0.0.1
set ::dsCmds(leftover) some_proc
set ::dsVals(leftover) "leftover 1 0 1 {x}"
stim::bind ess/old {a b}
set ::deinit_calls 0
proc stim_deinit {} { incr ::deinit_calls }
proc stim_init {} { error "the previous script's stim_init must be reset" }
set qpcs::added {}
set qpcs::current [dict create ess/dial/pointer [reply ess/dial/pointer 1 9,9,1,0]]
set qpcs::got {}
set r [stim::prelude playback]
check "prelude playback returns its mode" [expr {$r eq "playback"}]
check "prelude runs the outgoing script's stim_deinit once" [expr {$::deinit_calls == 1}]
check "prelude resets stim_init to a no-op" [expr {[catch {stim_init}] == 0}]
check "prelude resets stim_deinit to a no-op" \
    [expr {[catch {stim_deinit}] == 0 && $::deinit_calls == 1}]
check "prelude drops every ::dsCmds entry" [expr {![info exists ::dsCmds(leftover)]}]
check "prelude drops every ::dsVals entry" [expr {![info exists ::dsVals(leftover)]}]
check "prelude drops the previous bindings" [expr {[llength [stim::bindings]] == 0}]
check "playback: ::dservhost is unset" [expr {![info exists ::dservhost]}]
check "stim::playback reads 1" [expr {[stim::playback] == 1}]
check "playback installs readdg for stimdg" \
    [expr {[info exists ::dsCmds(stimdg)] && $::dsCmds(stimdg) eq "readdg"}]
foreach p {dserv_send dserv_send_string dserv_send_evt dserv_tag_evt dserv_return_close
           onMousePress onMouseRelease onMouseMove} {
    check "playback defines $p" [expr {[info procs ::$p] ne ""}]
}
check "playback dserv_send is a no-op" [expr {[catch {dserv_send a/b 1} e] == 0 && $e eq ""}]
check "playback dserv_send_string is a no-op" \
    [expr {[catch {dserv_send_string a/b hi} e] == 0 && $e eq ""}]
check "playback dserv_send_evt is a no-op" [expr {[catch {dserv_send_evt a/b {1 2}}] == 0}]
check "playback dserv_tag_evt is a no-op" [expr {[catch {dserv_tag_evt {A B} 0 0 0 0}] == 0}]
check "playback mouse handlers are no-ops" \
    [expr {[catch {onMousePress; onMouseMove 3 4; onMouseRelease}] == 0}]

# bind under playback: recorded, nothing asked of any server, no chatter
set r [stim::bind ess/dial/pointer {x y show band}]
check "playback bind returns 0" [expr {$r == 0}]
check "playback bind asks no server" [expr {$qpcs::added eq {}}]
check "playback bind reads no starting value" \
    [expr {$qpcs::got eq {} && [stim::get ess/dial/pointer x] eq ""}]
set qpcs::current {}
check "playback bind is recorded" [expr {[llength [stim::bindings]] == 1}]

# inject: the replay's delivery path, the same line stim2 would build
set r [stim::inject ess/dial/pointer "2.5,-1,1,0" 1 1793000000000000]
check "inject returns 1 when a handler ran" [expr {$r == 1}]
check "inject dispatched into the binding" [expr {[stim::count ess/dial/pointer] == 1}]
check "inject: fields read back" \
    [expr {[stim::get ess/dial/pointer x] eq "2.5" && [stim::get ess/dial/pointer show] eq "1"}]
check "inject stores stim2's line in ::dsVals" \
    [expr {$::dsVals(ess/dial/pointer) eq [list ess/dial/pointer 1 1793000000000000 10 "2.5,-1,1,0"]}]
check "inject of an unbound name returns 0" [expr {[stim::inject ess/nothing 1] == 0}]
check "inject defaults the timestamp" \
    [expr {[stim::inject ess/dial/pointer "1,1,0,0"] == 1 && [lindex $::dsVals(ess/dial/pointer) 2] > 0}]
# a value with braces and spaces survives the list round trip
stim::bind ess/text {t}
stim::inject ess/text "a {b} c"
check "inject preserves braces and spaces in the value" [expr {[stim::get ess/text t] eq "a {b} c"}]

# ---- the prelude, live form ------------------------------------------------
# Under tclsh with a local listener for the return socket and the qpcs
# recorders: the registration, the stimdg match, the socket, the helpers.
proc qpcs::dsStimRegister {server {port 4620}} { lappend ::registered $server; return 1 }
proc qpcs::dsSocketSendBinary {sock varname dl} { lappend ::sent [list $varname $dl] }
proc qpcs::dsSocketSendBytes {sock varname val {type 0}} { lappend ::sent [list $varname $val $type] }
proc qpcs::dsPut {server varname val} { lappend ::put [list $varname $val] }
package provide qpcs 3.43
set ::registered {}; set ::sent {}; set ::put {}
set ::accepted 0
proc accept {chan addr port} { incr ::accepted; set ::server_chan $chan }
set listener [socket -server accept 0]
set lport [lindex [fconfigure $listener -sockname] 2]
set qpcs::added {}
set qpcs::unregistered 0
set ::mouse_bridge_mouse 0
# stim2's screen_set and dlsh's dl_create/dl_local as the mouse bridge uses
# them: a window of 960x540 framebuffer pixels at 2x desktop scaling (480x270
# in the cursor's points), which the test resizes later
array set ::screen {WinWidth 960 WinHeight 540 ScaleX 2.0 ScaleY 2.0}
proc screen_set {name args} {
    if {[llength $args]} { set ::screen($name) [lindex $args 0] }
    set ::screen($name)
}
proc dl_create {type args} { return $args }
proc dl_local {var val} { uplevel 1 [list set $var $val] }
set ::MouseXPos 0; set ::MouseYPos 0
set r [stim::prelude live -host 127.0.0.1 -port $lport]
check "prelude live returns its mode" [expr {$r eq "live"}]
check "live: ::dservhost set from -host" [expr {$::dservhost eq "127.0.0.1"}]
check "stim::playback reads 0 again" [expr {[stim::playback] == 0}]
check "live drops the playback bindings" [expr {[llength [stim::bindings]] == 0}]
check "live: dsStimUnregister then dsStimRegister" \
    [expr {$qpcs::unregistered == 1 && $::registered eq {127.0.0.1}}]
check "live: the stimdg match is added" [expr {$qpcs::added eq {{127.0.0.1 stimdg}}}]
check "live: readdg handles stimdg" [expr {$::dsCmds(stimdg) eq "readdg"}]
update
check "live: the return socket connected to -host:-port" \
    [expr {$::accepted == 1 && [info exists ::dserv_return_sock]}]
dserv_send a/b somedl
dserv_send_string a/c hello
check "live: dserv_send / dserv_send_string go through qpcs over the socket" \
    [expr {$::sent eq {{a/b somedl} {a/c hello 1}}}] "sent {$::sent}"
set ::put {}
puts "hello stdout"
check "live: puts goes to stim/stdout via dsPut" \
    [expr {$::put eq [list [list stim/stdout "hello stdout\n"]]}] "put {$::put}"
check "live: _puts is the original puts" [expr {[info commands _puts] ne ""}]
set r [stim::bind ess/dial/pointer {x y show band}]
check "live bind registers with the server again" \
    [expr {$r == 1 && [lindex $qpcs::added end] eq {127.0.0.1 ess/dial/pointer}}]

# ---- the mouse-as-touch bridge: events in the grid ESS read at configure --
# ESS takes ess/screen_w|h from WinWidth|Height / ScaleX|Y at configure_stim
# and maps touch pixels to degrees with them for the whole load, so the
# bridge must keep reporting in that grid (480x270 here) whatever the
# window's size becomes.
check "bridge: the grid is the window in points at configure" \
    [expr {$::mouse_bridge_w == 480 && $::mouse_bridge_h == 270}] \
    "got $::mouse_bridge_w x $::mouse_bridge_h"
set ::sent {}
set ::MouseXPos 100; set ::MouseYPos 50
onMousePress
check "bridge: a press reports the cursor as is while the window is unchanged" \
    [expr {[lindex $::sent end] eq {mtouch/event {100 50 0}}}] "sent {$::sent}"
# the window grows to 1920x1080 (960x540 points): the same spot on the
# display is now under the cursor at 200,100 and must still report as 100,50
set ::screen(WinWidth) 1920; set ::screen(WinHeight) 1080
set ::MouseXPos 200; set ::MouseYPos 100
onMouseRelease
check "bridge: after a resize the release is scaled back to the grid" \
    [expr {[lindex $::sent end] eq {mtouch/event {100 50 2}}}] "sent {$::sent}"
set ::mouse_bridge_drag 1
onMousePress
onMouseMove 400 300
check "bridge: a drag is scaled too" \
    [expr {[lindex $::sent end] eq {mtouch/event {200 150 1}}}] "sent {$::sent}"
onMouseMove 400 300
check "bridge: an unmoved drag sends nothing" \
    [expr {[lindex $::sent end] eq {mtouch/event {200 150 1}} && [llength $::sent] == 4}] \
    "sent {$::sent}"
set ::mouse_bridge_drag 0
onMouseRelease
# a window shrunk to a third (odd sizes): rounding, not truncation
set ::screen(WinWidth) 320; set ::screen(WinHeight) 180
set ::MouseXPos 53; set ::MouseYPos 29
onMousePress
check "bridge: a shrunk window scales up, rounded" \
    [expr {[lindex $::sent end] eq {mtouch/event {159 87 0}}}] "sent {$::sent}"
onMouseRelease
set ::screen(WinWidth) 960; set ::screen(WinHeight) 540

check "prelude live without -host errors" [catch {stim::prelude live}]
check "prelude with an unknown mode errors" [catch {stim::prelude sideways}]
check "prelude playback with options errors" [catch {stim::prelude playback -x 1}]

# back to playback: the socket is closed and puts is plain again
set sock_before $::dserv_return_sock
stim::prelude playback
check "playback after live closes the return socket" \
    [expr {![info exists ::dserv_return_sock] && [catch {fconfigure $sock_before}]}]
set ::put {}
puts -nonewline ""
check "playback after live: puts no longer goes to dsPut" [expr {$::put eq {}}]
close $listener

report "\n$::passes passed, $::fails failed"
exit [expr {$::fails ? 1 : 0}]
