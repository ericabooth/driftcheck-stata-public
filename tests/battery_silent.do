* ==============================================================================
* battery_silent.do: test battery for the silent-change options of
* driftcheck labels (driftcheck 0.2.0)
* Tests gold() accuracy, holdout() with gap(), canary(), margin() (one-sided
* signed-rank test), prob() with gold() (Brier score), the settings options
* llm() fingerprint() temperature() seed() prompt() against the reference
* metadata, log() ledger lines, nostop against stop, and the error paths.
* Every returned result is checked against an independent calculation in
* Stata or Python.
* Run from any scratch directory:
*   stata-mp -b do battery_silent.do "<package folder>"
* Judge by the log: it ends with "BATTERY silent PASSED", and it has no
* failed assertion.
* ==============================================================================

* --- paths: set once here; nothing below is hard-coded -----------------------
if `"`1'"' != "" global pkgroot `"`1'"'
if `"$pkgroot"' == "" {
    capture confirm file `"`c(pwd)'/driftcheck.ado"'
    if !_rc global pkgroot `"`c(pwd)'"'
    else {
        findfile driftcheck.ado
        local _fn `"`r(fn)'"'
        global pkgroot = substr(`"`_fn'"', 1, strlen(`"`_fn'"') - strlen("/driftcheck.ado"))
    }
}

version 16.0
clear all
capture quietly python query
if _rc {
    display as error "these tests need Stata with Python set up"
    exit 198
}
set more off
set varabbrev off
adopath ++ "$pkgroot"
which driftcheck

* a scratch folder for the files the tests write
tempfile tf
global dcw "`tf'_silent"
mkdir "$dcw"
cd "$dcw"

* --- helpers -----------------------------------------------------------------
* two numbers are equal, or both missing
capture program drop _eq
program define _eq
    args a b tol
    if "`tol'" == "" local tol 1e-12
    if missing(`a') & missing(`b') exit
    if missing(`a') | missing(`b') | reldif(`a', `b') > `tol' {
        display as error "not equal: `a' vs `b'"
        exit 9
    }
end

* SHA-256 of a file or a text, computed here in Python, independently of
* the ado's own helper
capture program drop _sha
program define _sha, rclass
    args mode what
    local h ""
    if "`mode'" == "file" {
        python: import hashlib; from sfi import Macro; Macro.setLocal("h", hashlib.sha256(open(Macro.getLocal("what"), "rb").read()).hexdigest())
    }
    else {
        python: import hashlib; from sfi import Macro; Macro.setLocal("h", hashlib.sha256(Macro.getLocal("what").encode("utf-8")).hexdigest())
    }
    return local h "`h'"
end

* the reference: 40 rows, string answers a/b/c, gold answers on rows 1-35
* (the reference is wrong on 4 of them), holdout rows 31-40, canaries 5-7,
* margins, probabilities (missing on row 3), and stored settings
clear
set seed 20261220
set obs 40
generate int id = _n
generate str1 ans = word("a b c", 1 + floor(3*runiform()))
generate str1 gold = ans
replace gold = cond(ans == "a", "b", "a") if inlist(id, 2, 9, 17, 33)
replace gold = "" if id >= 36
generate byte holdout = id > 30
generate byte canary = inlist(id, 5, 6, 7)
generate double margin = 0.6 + 0.4*runiform()
generate double prob = 0.5 + 0.5*runiform()
replace prob = . if id == 3
* a prompt file
tempname pf
file open `pf' using prompt_v1.txt, write text replace
file write `pf' "Classify the barrier in the note as transport, childcare, or schedule." _n
file close `pf'
driftcheck freeze using ref_a, llm("model-2026-01-01") fingerprint("fp_abc") ///
    temperature("0") seed("42") prompt("prompt_v1.txt") note("silent battery")
save ref_a_copy, replace

* the rerun: answers change on rows 31-36 (holdout) and row 5 (a canary),
* row 10 is blank now, row 40 is dropped, and row 41 is new; margins fall
* on every row; probabilities move
generate u = runiform()
replace ans = cond(ans == "c", "a", "c") if inrange(id, 31, 36) | id == 5
replace ans = "" if id == 10
replace margin = margin - 0.05 - 0.1*u
replace prob = min(1, max(0, prob + 0.2*(u - 0.5)))
replace prob = . if id == 3
drop if id == 40
set obs 40
replace id = 41 in 40
replace ans = "b" in 40
replace margin = 0.8 in 40
replace prob = 0.7 in 40
drop gold holdout canary u
save now_a, replace

* the independent comparison: merge by hand, mark same/changed
use ref_a_copy, clear
rename (ans margin prob) (ans_r margin_r prob_r)
merge 1:1 id using now_a
generate byte same = _merge == 3 & ans == ans_r
save cmp_a, replace

* ==============================================================================
* Test silent-1: gold() accuracy against a hand count; gold() adds no warning
* verifies r(gold_now) and r(gold_ref) on string answers with blank gold rows,
* a blank answer now, a dropped row, and a new row
* ==============================================================================
display as text "{hline 70}"
display as text "TEST silent-1: gold() accuracy"
use cmp_a, clear
count if gold != "" & _merge == 3
local ng = r(N)
assert `ng' == 35
count if gold != "" & _merge == 3 & ans == gold & ans != ""
local gnow = r(N) / `ng'
count if gold != "" & _merge == 3 & ans_r == gold
local gref = r(N) / `ng'
assert reldif(`gref', 31/35) < 1e-12
use now_a, clear
driftcheck labels ans using ref_a, id(id) minagree(0.5) gold(gold)
_eq r(gold_now) `gnow'
_eq r(gold_ref) `gref'
assert r(warnings) == 0
* the other silent results are not returned when their options are not given
assert missing(r(agree_holdout)) & missing(r(canary_failed)) & missing(r(margin_p)) & missing(r(brier_now))

* ==============================================================================
* Test silent-2: gold() with numeric codes, value labels, and missing gold
* verifies gold accuracy when answers are labeled numeric codes, gold is
* missing (.) on some rows, and the answer now is missing on one checked row
* ==============================================================================
display as text "{hline 70}"
display as text "TEST silent-2: gold() numeric labeled codes"
clear
input int id byte code byte gold
1 1 1
2 2 2
3 3 3
4 1 2
5 2 2
6 3 .
7 1 1
8 2 .
end
label define codes 1 "transport" 2 "childcare" 3 "schedule"
label values code codes
label values gold codes
driftcheck freeze using ref_n
replace code = 3 if id == 1
replace code = . if id == 3
replace code = 2 if id == 4
drop gold
driftcheck labels code using ref_n, id(id) minagree(0.1) gold(gold)
* 6 checked rows; reference matches gold on 1 2 3 5 7 (5 of 6); now on 2 4 5 7
_eq r(gold_ref) 5/6
_eq r(gold_now) 4/6
* a string gold against numeric answers is a type mismatch
use ref_n, clear
tostring gold, generate(gold_s)
driftcheck freeze using ref_ns, replace
drop gold gold_s
capture driftcheck labels code using ref_ns, id(id) minagree(0.1) gold(gold_s)
assert _rc == 109

* ==============================================================================
* Test silent-3: gold() with every gold value missing returns no accuracy
* verifies that no r(gold_now) or r(gold_ref) is posted and the run passes
* ==============================================================================
display as text "{hline 70}"
display as text "TEST silent-3: gold() all missing"
use ref_n, clear
replace gold = .
driftcheck freeze using ref_g0
driftcheck labels code using ref_g0, id(id) minagree(0.1) gold(gold)
assert missing(r(gold_now)) & missing(r(gold_ref))
assert r(agree) == 1

* ==============================================================================
* Test silent-4: prob() with gold(): Brier scores computed by hand
* verifies r(brier_now) and r(brier_ref) as means of (prob - correct)^2 over
* checked, matched rows with a stated probability, and that prob() alone is
* refused with r(198)
* ==============================================================================
display as text "{hline 70}"
display as text "TEST silent-4: prob() Brier score"
use cmp_a, clear
generate double bn = (prob - (ans == gold))^2 if gold != "" & _merge == 3 & !missing(prob)
generate double br = (prob_r - (ans_r == gold))^2 if gold != "" & _merge == 3 & !missing(prob_r)
summarize bn, meanonly
local bnow = r(mean)
local nbn = r(N)
summarize br, meanonly
local bref = r(mean)
local nbr = r(N)
* row 3 has no probability, so 34 of the 35 checked rows count
assert `nbn' == 34 & `nbr' == 34
use now_a, clear
driftcheck labels ans using ref_a, id(id) minagree(0.5) gold(gold) prob(prob)
_eq r(brier_now) `bnow'
_eq r(brier_ref) `bref'
* a perfect forecaster: prob 1 on correct rows, 0 on wrong rows, scores 0
use ref_n, clear
generate double prob = cond(code == gold, 1, 0) if !missing(gold)
driftcheck freeze using ref_b0
driftcheck labels code using ref_b0, id(id) minagree(0.1) gold(gold) prob(prob)
_eq r(brier_ref) 0
_eq r(brier_now) 0
* prob() without gold() is refused
use now_a, clear
capture driftcheck labels ans using ref_a, id(id) minagree(0.5) prob(prob)
assert _rc == 198

* ==============================================================================
* Test silent-5: holdout() with the default gap(0.10)
* verifies r(agree_holdout) and r(agree_working) against hand counts and the
* holdout warning when working agreement exceeds holdout agreement by > 0.10
* ==============================================================================
display as text "{hline 70}"
display as text "TEST silent-5: holdout() default gap"
use cmp_a, clear
count if _merge == 3 & holdout == 1
local nh = r(N)
count if _merge == 3 & holdout == 1 & same
local ah = r(N) / `nh'
count if _merge == 3 & holdout != 1
local nw = r(N)
count if _merge == 3 & holdout != 1 & same
local aw = r(N) / `nw'
* holdout rows 31-39 matched (40 dropped), 6 changed: 3 of 9; working 28 of 30
assert `nh' == 9 & `nw' == 30
assert reldif(`ah', 3/9) < 1e-12 & reldif(`aw', 28/30) < 1e-12
use now_a, clear
driftcheck labels ans using ref_a, id(id) minagree(0.5) holdout(holdout)
_eq r(agree_holdout) `ah'
_eq r(agree_working) `aw'
assert r(warnings) == 1

* ==============================================================================
* Test silent-6: gap() moves the holdout warning, and the boundary is strict
* verifies no warning with gap(0.7), a warning with gap(0.5), and, on a
* designed case with agreement 1 against 0.75 (difference exactly 0.25), no
* warning at gap(0.25) but a warning at gap(0.2499)
* ==============================================================================
display as text "{hline 70}"
display as text "TEST silent-6: gap() and its boundary"
use now_a, clear
driftcheck labels ans using ref_a, id(id) minagree(0.5) holdout(holdout) gap(0.7)
assert r(warnings) == 0
driftcheck labels ans using ref_a, id(id) minagree(0.5) holdout(holdout) gap(0.5)
assert r(warnings) == 1
clear
set obs 8
generate int id = _n
generate str1 ans = "a"
generate byte holdout = id > 4
driftcheck freeze using ref_gap
replace ans = "b" if id == 8
drop holdout
driftcheck labels ans using ref_gap, id(id) minagree(0.5) holdout(holdout) gap(0.25)
_eq r(agree_holdout) 0.75
_eq r(agree_working) 1
assert r(warnings) == 0
driftcheck labels ans using ref_gap, id(id) minagree(0.5) holdout(holdout) gap(0.2499)
assert r(warnings) == 1
* holdout agreement above working agreement never warns (one-sided)
replace ans = "a" if id == 8
replace ans = "b" if id == 1
driftcheck labels ans using ref_gap, id(id) minagree(0.5) holdout(holdout) gap(0)
_eq r(agree_holdout) 1
_eq r(agree_working) 0.75
assert r(warnings) == 0

* ==============================================================================
* Test silent-7: holdout() edge cases
* verifies that with no holdout rows (all 0) nothing is returned, that a
* missing holdout flag counts as a working row, and that none agreeing on
* either side gives 0 and 0 with no warning
* ==============================================================================
display as text "{hline 70}"
display as text "TEST silent-7: holdout() edge cases"
clear
set obs 10
generate int id = _n
generate str1 ans = "a"
generate byte h0 = 0
generate byte hm = cond(id <= 3, 1, cond(id <= 6, ., 0))
driftcheck freeze using ref_h
drop h0 hm
driftcheck labels ans using ref_h, id(id) minagree(0.5) holdout(h0)
assert missing(r(agree_holdout)) & missing(r(agree_working))
replace ans = "b" if inlist(id, 4, 5)
driftcheck labels ans using ref_h, id(id) minagree(0.5) holdout(hm)
* holdout rows 1-3 all same; working rows 4-10 (4-6 missing flag): 5 of 7
_eq r(agree_holdout) 1
_eq r(agree_working) 5/7
replace ans = "b"
driftcheck labels ans using ref_h, id(id) minagree(0) holdout(hm)
_eq r(agree_holdout) 0
_eq r(agree_working) 0
assert r(warnings) == 0

* ==============================================================================
* Test silent-8: canary() failures counted by hand, with the warning
* verifies r(canary_failed) (a changed canary and a blank canary both fail),
* one warning, and a clean run with 0 failures and no warning
* ==============================================================================
display as text "{hline 70}"
display as text "TEST silent-8: canary()"
use cmp_a, clear
count if _merge == 3 & canary == 1 & !same
local ncf = r(N)
assert `ncf' == 1
use now_a, clear
driftcheck labels ans using ref_a, id(id) minagree(0.5) canary(canary)
assert r(canary_failed) == `ncf'
assert r(warnings) == 1
* blank the answer on canary row 6 as well
replace ans = "" if id == 6
driftcheck labels ans using ref_a, id(id) minagree(0.5) canary(canary)
assert r(canary_failed) == 2
assert r(warnings) == 1
* all canaries right
use ref_a_copy, clear
drop canary
driftcheck labels ans using ref_a, id(id) minagree(0.5) canary(canary)
assert r(canary_failed) == 0
assert r(warnings) == 0
assert r(agree) == 1
* no canary rows: canary_failed is 0 and no warning
use ref_h, clear
driftcheck labels ans using ref_h, id(id) minagree(0.5) canary(h0)
assert r(canary_failed) == 0
assert r(warnings) == 0

* ==============================================================================
* Test silent-9: margin() one-sided signed-rank p against signrank r(z)
* verifies r(margin_p) == normal(z) from signrank on unchanged answers only,
* the warning when margins fall, and alpha() moving the warning
* ==============================================================================
display as text "{hline 70}"
display as text "TEST silent-9: margin()"
use cmp_a, clear
signrank margin = margin_r if _merge == 3 & same & !missing(margin, margin_r)
local pm = normal(r(z))
assert `pm' < 0.05
use now_a, clear
driftcheck labels ans using ref_a, id(id) minagree(0.5) margin(margin)
_eq r(margin_p) `pm'
assert r(warnings) == 1
* alpha() below the p-value removes the warning; the p-value is unchanged
local a2 = `pm' / 2
driftcheck labels ans using ref_a, id(id) minagree(0.5) margin(margin) alpha(`a2')
_eq r(margin_p) `pm'
assert r(warnings) == 0
* rising margins: p near 1, no warning
use cmp_a, clear
replace margin = margin + 0.3
signrank margin = margin_r if _merge == 3 & same & !missing(margin, margin_r)
local pup = normal(r(z))
assert `pup' > 0.95
use now_a, clear
replace margin = margin + 0.3
driftcheck labels ans using ref_a, id(id) minagree(0.5) margin(margin)
_eq r(margin_p) `pup'
assert r(warnings) == 0

* ==============================================================================
* Test silent-10: margin() edge cases
* verifies that 5 usable pairs give no margin_p while 6 do, that identical
* margins (all zero differences) give the same result as signrank, and the
* error codes for a string margin (109), a margin missing from memory (109),
* and a margin missing from the reference (111)
* ==============================================================================
display as text "{hline 70}"
display as text "TEST silent-10: margin() edge cases"
clear
set obs 6
generate int id = _n
generate str1 ans = "a"
generate double margin = 0.5 + id/10
driftcheck freeze using ref_m6
replace margin = margin - 0.2
replace margin = . if id == 6
driftcheck labels ans using ref_m6, id(id) minagree(0.5) margin(margin)
assert missing(r(margin_p))
replace margin = 0.5 + 6/10 - 0.2 if id == 6
signrank margin = (0.5 + id/10)
local mp6 = normal(r(z))
driftcheck labels ans using ref_m6, id(id) minagree(0.5) margin(margin)
_eq r(margin_p) `mp6'
driftcheck labels ans using ref_m6, id(id) minagree(0.5) margin(margin)
assert r(margin_p) < 0.05
* identical margins
replace margin = 0.5 + id/10
local mp_same = .
quietly signrank margin = (0.5 + id/10)
local mp_same = normal(r(z))
driftcheck labels ans using ref_m6, id(id) minagree(0.5) margin(margin)
_eq r(margin_p) `mp_same'
assert r(warnings) == 0
* a string margin in memory
tostring margin, replace force
capture driftcheck labels ans using ref_m6, id(id) minagree(0.5) margin(margin)
assert _rc == 109
* no margin in memory
drop margin
capture driftcheck labels ans using ref_m6, id(id) minagree(0.5) margin(margin)
assert _rc == 109
* no margin in the reference
generate double margin2 = 1
capture driftcheck labels ans using ref_m6, id(id) minagree(0.5) margin(margin2)
assert _rc == 111

* ==============================================================================
* Test silent-11: settings options against the reference metadata
* verifies the stored hashes (prompt file and prompt text) against Python's
* hashlib, no warning when every setting matches, one warning per differing
* setting (5 in all), no warning for settings not given now, and a warning
* when the prompt file's contents change
* ==============================================================================
display as text "{hline 70}"
display as text "TEST silent-11: llm() fingerprint() temperature() seed() prompt()"
use ref_a, clear
_sha file "prompt_v1.txt"
local hfile "`r(h)'"
assert "`: char _dta[driftcheck_prompt]'" == "`hfile'"
assert "`: char _dta[driftcheck_llm]'" == "model-2026-01-01"
assert "`: char _dta[driftcheck_fingerprint]'" == "fp_abc"
assert "`: char _dta[driftcheck_temperature]'" == "0"
assert "`: char _dta[driftcheck_seed]'" == "42"
use ref_a_copy, clear
drop gold holdout canary
driftcheck labels ans using ref_a, id(id) minagree(0.5) llm("model-2026-01-01") ///
    fingerprint("fp_abc") temperature("0") seed("42") prompt("prompt_v1.txt")
assert r(warnings) == 0
driftcheck labels ans using ref_a, id(id) minagree(0.5) llm("model-2026-06-01") ///
    fingerprint("fp_abc") temperature("0") seed("42") prompt("prompt_v1.txt")
assert r(warnings) == 1
driftcheck labels ans using ref_a, id(id) minagree(0.5) llm("model-2026-06-01") ///
    fingerprint("fp_xyz") temperature("0.7") seed("7") prompt("a different prompt")
assert r(warnings) == 5
* settings not given now are not compared
driftcheck labels ans using ref_a, id(id) minagree(0.5) fingerprint("fp_abc")
assert r(warnings) == 0
* the prompt file edited after freeze
tempname pf2
file open `pf2' using prompt_v1.txt, write text replace
file write `pf2' "Classify the barrier in the note as transport, childcare, schedule, or none." _n
file close `pf2'
driftcheck labels ans using ref_a, id(id) minagree(0.5) prompt("prompt_v1.txt")
assert r(warnings) == 1
* a reference frozen with a text prompt stores the hash of the text
driftcheck freeze using ref_t, prompt("Classify the barrier.") llm("m1")
use ref_t, clear
_sha text "Classify the barrier."
assert "`: char _dta[driftcheck_prompt]'" == "`r(h)'"
driftcheck labels ans using ref_t, id(id) minagree(0.5) prompt("Classify the barrier.") llm("m1")
assert r(warnings) == 0
driftcheck labels ans using ref_t, id(id) minagree(0.5) prompt("Classify the barrier!") llm("m1")
assert r(warnings) == 1
* a reference with no stored settings: nothing to compare
driftcheck labels ans using ref_h, id(id) minagree(0) llm("anything") seed("1")
assert r(warnings) == 0

* ==============================================================================
* Test silent-12: warnings add up across the silent checks
* verifies r(warnings) == holdout + canary + margin + settings (1+1+1+2)
* ==============================================================================
display as text "{hline 70}"
display as text "TEST silent-12: all silent options together"
use now_a, clear
driftcheck labels ans using ref_a, id(id) minagree(0.5) gold(gold) prob(prob) ///
    holdout(holdout) canary(canary) margin(margin) llm("model-2026-06-01") ///
    fingerprint("fp_abc") temperature("1") seed("42")
assert r(warnings) == 5
_eq r(gold_now) `gnow'
_eq r(brier_now) `bnow'
_eq r(agree_holdout) `ah'
assert r(canary_failed) == 1
_eq r(margin_p) `pm'

* ==============================================================================
* Test silent-13: stop vs nostop with the silent options
* verifies r(9) when agreement is below minagree(), and that nostop returns
* the silent results unchanged
* ==============================================================================
display as text "{hline 70}"
display as text "TEST silent-13: stop and nostop"
use now_a, clear
capture driftcheck labels ans using ref_a, id(id) minagree(0.99) gold(gold) holdout(holdout)
assert _rc == 9
driftcheck labels ans using ref_a, id(id) minagree(0.99) gold(gold) holdout(holdout) ///
    canary(canary) nostop
_eq r(gold_now) `gnow'
_eq r(agree_holdout) `ah'
assert r(canary_failed) == 1
* silent warnings alone never stop the run
driftcheck labels ans using ref_a, id(id) minagree(0.5) holdout(holdout) canary(canary) ///
    margin(margin) llm("other")
assert r(warnings) == 4

* ==============================================================================
* Test silent-14: log() writes a ledger line that verifies independently
* verifies the fields of each line (check, reference, llm, fingerprint, n,
* statistic, status, detail), the chain (previous = hash of the line before),
* and each hash against Python's hashlib; then verifylog agrees
* ==============================================================================
display as text "{hline 70}"
display as text "TEST silent-14: log()"
capture erase silent.log
use now_a, clear
driftcheck labels ans using ref_a, id(id) minagree(0.5) holdout(holdout) canary(canary) ///
    llm("model-2026-01-01") fingerprint("fp_abc") log(silent.log)
local n1 = r(N)
local a1 = r(agree)
local w1 = r(warnings)
driftcheck labels ans using ref_a, id(id) minagree(0.99) nostop log(silent.log)
confirm file silent.log
python:
import hashlib
from sfi import Macro
rows = [l.rstrip("\n") for l in open("silent.log", encoding="utf-8") if l.strip() and not l.startswith("#")]
ok = len(rows) == 2
prev = "start"
f = []
for r in rows:
    f.append(r.split("\t"))
    x = f[-1]
    ok = ok and len(x) == 12
    ok = ok and x[10] == prev
    ok = ok and hashlib.sha256("\t".join(x[:11]).encode("utf-8")).hexdigest() == x[11]
    prev = x[11]
Macro.setLocal("pyok", "1" if ok else "0")
for j, x in enumerate(f):
    for k, v in enumerate(x[:10]):
        Macro.setLocal("f%d_%d" % (j + 1, k), v)
end
assert `pyok' == 1
assert "`f1_0'" == "1" & "`f2_0'" == "2"
assert "`f1_2'" == "labels ans"
assert "`f1_3'" == "ref_a.dta"
assert "`f1_4'" == "model-2026-01-01"
assert "`f1_5'" == "fp_abc"
assert "`f1_6'" == "`n1'"
assert "`f1_7'" == "agree=" + strofreal(`a1', "%6.4f")
assert "`f1_8'" == "warn"
assert strpos("`f1_9'", "warnings=`w1'")
assert "`f2_8'" == "stop"
assert "`f2_4'" == "" & "`f2_5'" == ""
driftcheck verifylog using silent.log
assert r(N) == 2 & r(broken) == 0

* ==============================================================================
* Test silent-15: string and multi-variable ids, and prefix-like names
* verifies gold/holdout/canary on id(site person) with a string site, and that
* gold(g) uses g, not g2, even though g is a prefix of g2 and g2 comes first
* ==============================================================================
display as text "{hline 70}"
display as text "TEST silent-15: multi-variable ids and prefix names"
clear
set obs 12
generate str5 site = cond(_n <= 6, "north", "south")
generate byte person = mod(_n - 1, 6) + 1
generate str1 ans = cond(mod(_n, 2), "x", "y")
generate str1 g2 = "z"
generate str1 g = ans
replace g = "y" if _n == 1
generate byte hold = _n > 8
generate byte hold2 = 0
generate byte can = _n == 2
driftcheck freeze using ref_s
replace ans = "x" if _n == 2
drop g g2 hold hold2 can
driftcheck labels ans using ref_s, id(site person) minagree(0.5) gold(g) holdout(hold) canary(can)
* gold: the reference matches on 11 of 12 (not row 1); now on 10 (not rows 1, 2)
_eq r(gold_ref) 11/12
_eq r(gold_now) 10/12
_eq r(agree_holdout) 1
_eq r(agree_working) 7/8
assert r(canary_failed) == 1
* a gold name that the reference lacks (only a longer name) is refused
capture driftcheck labels ans using ref_s, id(site person) minagree(0.5) gold(ho)
assert _rc == 111

* ==============================================================================
* Test silent-16: a named variable missing from the reference or memory
* verifies r(111) for gold(), holdout(), canary(), and prob() missing from
* the reference, and r(111) for prob() missing from memory
* ==============================================================================
display as text "{hline 70}"
display as text "TEST silent-16: missing variables"
use now_a, clear
generate str1 extra = "a"
foreach o in gold holdout canary {
    capture driftcheck labels ans using ref_a, id(id) minagree(0.5) `o'(nosuchvar)
    assert _rc == 111
}
capture driftcheck labels ans using ref_a, id(id) minagree(0.5) gold(extra)
assert _rc == 111
capture driftcheck labels ans using ref_a, id(id) minagree(0.5) gold(gold) prob(extra2)
assert _rc == 111
drop prob
capture driftcheck labels ans using ref_a, id(id) minagree(0.5) gold(gold) prob(prob)
assert _rc == 111
* the data in memory are unchanged after each error
confirm variable extra
assert _N == 40

* ==============================================================================
* Test silent-17: gold() rows dropped now, a missing reference answer, and a
* gold variable left in memory
* verifies by hand count that rows only in the reference are not scored, that
* a missing reference answer on a checked row counts as wrong for gold_ref,
* and that gold values in memory are ignored (the reference's gold is used)
* ==============================================================================
display as text "{hline 70}"
display as text "TEST silent-17: gold() edge rows"
clear
input int id byte code byte gold
1 1 1
2 . 2
3 3 3
4 1 1
5 3 2
6 3 3
7 1 1
8 2 2
end
driftcheck freeze using ref_g17
drop if id == 8
replace code = 2 if inlist(id, 2, 4, 7)
replace gold = 9
* matched checked rows 1-7; reference right on 1 3 4 6 7; now right on 1 2 3 6
driftcheck labels code using ref_g17, id(id) minagree(0.1) gold(gold)
_eq r(gold_ref) 5/7
_eq r(gold_now) 4/7
assert r(missing) == 1 & r(changed) == 3
* the same counts from an independent merge
preserve
rename (code gold) (code_n gold_n)
merge 1:1 id using ref_g17
count if _merge == 3 & !missing(gold) & code == gold
assert r(N) / 7 == 5/7
count if _merge == 3 & !missing(gold) & code_n == gold
assert r(N) / 7 == 4/7
restore

* ==============================================================================
* Test silent-18: prob() Brier scores with probabilities missing on one side
* verifies brier_ref = 0.175 and brier_now = 0.305 computed by hand (a
* missing answer now scores as wrong), a missing brier_now when every
* probability now is missing, no Brier score when there are no gold rows,
* and r(109) for a string prob()
* ==============================================================================
display as text "{hline 70}"
display as text "TEST silent-18: prob() edge rows"
clear
input int id byte code byte gold double prob
1 1 1 .9
2 2 2 .8
3 3 1 .7
4 1 1 .
5 2 2 .6
6 3 . .5
end
driftcheck freeze using ref_p18
replace prob = .4 if id == 1
replace prob = .  if id == 2
replace prob = .9 if id == 4
replace code = .  if id == 5
drop gold
* reference: (.9-1)^2 + (.8-1)^2 + (.7-0)^2 + (.6-1)^2 = .70 over 4 rows
* now:       (.4-1)^2 + (.7-0)^2 + (.9-1)^2 + (.6-0)^2 = 1.22 over 4 rows
driftcheck labels code using ref_p18, id(id) minagree(0.1) gold(gold) prob(prob)
_eq r(brier_ref) 0.175 1e-12
_eq r(brier_now) 0.305 1e-12
_eq r(gold_ref) 4/5
_eq r(gold_now) 3/5
replace prob = .
driftcheck labels code using ref_p18, id(id) minagree(0.1) gold(gold) prob(prob)
assert missing(r(brier_now))
_eq r(brier_ref) 0.175 1e-12
tostring prob, replace force
capture driftcheck labels code using ref_p18, id(id) minagree(0.1) gold(gold) prob(prob)
assert _rc == 109
use ref_p18, clear
replace gold = .
driftcheck freeze using ref_p18g, replace
driftcheck labels code using ref_p18g, id(id) minagree(0.1) gold(gold) prob(prob)
assert missing(r(brier_now)) & missing(r(brier_ref)) & missing(r(gold_now))

* ==============================================================================
* Test silent-19: holdout() edge rows and the default gap boundary
* verifies that a row missing both times counts as agreeing, that new rows and
* the holdout variable in memory are ignored, that a difference of exactly
* 0.10 does not warn at the default gap while 0.20 does, that a flag of 2
* counts as a working row, that all-holdout rows return nothing, and r(109)
* for a string holdout flag in the reference
* ==============================================================================
display as text "{hline 70}"
display as text "TEST silent-19: holdout() edge rows"
clear
set obs 20
generate int id = _n
generate str1 ans = "a"
replace ans = "" if id == 11
generate byte holdout = id > 10
generate byte hall = 1
generate byte h2 = cond(id <= 10, 2, 1)
generate str1 hs = string(holdout)
driftcheck freeze using ref_h19
drop hall h2 hs
replace ans = "b" if id == 12
replace holdout = 0
set obs 21
replace id = 21 in 21
replace ans = "a" in 21
replace holdout = 1 in 21
* holdout rows 11-20: 9 of 10 same (row 11 blank both times); working 10 of 10
driftcheck labels ans using ref_h19, id(id) minagree(0.5) holdout(holdout)
_eq r(agree_holdout) 0.9
_eq r(agree_working) 1
assert r(new) == 1 & r(N) == 20
assert r(warnings) == 0
driftcheck labels ans using ref_h19, id(id) minagree(0.5) holdout(h2)
_eq r(agree_holdout) 0.9
_eq r(agree_working) 1
replace ans = "b" if id == 13
driftcheck labels ans using ref_h19, id(id) minagree(0.5) holdout(holdout)
_eq r(agree_holdout) 0.8
assert r(warnings) == 1
driftcheck labels ans using ref_h19, id(id) minagree(0.5) holdout(hall)
assert missing(r(agree_holdout)) & missing(r(agree_working))
assert r(warnings) == 0
capture driftcheck labels ans using ref_h19, id(id) minagree(0.5) holdout(hs)
assert _rc == 109

* ==============================================================================
* Test silent-20: canary() edge rows
* verifies that a canary row blank both times passes, that a change on a
* non-canary row and the canary variable in memory are ignored, that a flag
* of 2 is not a canary, and r(109) for a string canary flag in the reference
* ==============================================================================
display as text "{hline 70}"
display as text "TEST silent-20: canary() edge rows"
clear
set obs 10
generate int id = _n
generate str1 ans = "a"
replace ans = "" if id == 2
generate byte can = inrange(id, 1, 4)
generate byte can2 = cond(id == 5, 2, 0)
generate str1 cans = string(can)
driftcheck freeze using ref_c20
drop can2 cans
replace can = (id == 9)
replace ans = "b" if inlist(id, 5, 9)
driftcheck labels ans using ref_c20, id(id) minagree(0.5) canary(can)
assert r(canary_failed) == 0 & r(warnings) == 0
assert r(changed) == 2 & r(same) == 8
driftcheck labels ans using ref_c20, id(id) minagree(0.5) canary(can2)
assert r(canary_failed) == 0 & r(warnings) == 0
replace ans = "c" if id == 4
driftcheck labels ans using ref_c20, id(id) minagree(0.5) canary(can)
assert r(canary_failed) == 1 & r(warnings) == 1
capture driftcheck labels ans using ref_c20, id(id) minagree(0.5) canary(cans)
assert _rc == 109

* ==============================================================================
* Test silent-21: margin() p-value against a hand-computed signed-rank z
* verifies margin_p = normal((T+ - n(n+1)/4) / sqrt(n(n+1)(2n+1)/24)) with
* n = 8 distinct, nonzero differences and T+ = 3, that changed rows and new
* rows are left out, r(109) for a string margin in the reference, r(109)
* under varabbrev on when memory has only a longer name, and r(198) for
* alpha() outside (0, 0.5)
* ==============================================================================
display as text "{hline 70}"
display as text "TEST silent-21: margin() by hand"
clear
set obs 10
generate int id = _n
generate str1 ans = "a"
generate double margin = 1 + id/10
generate str8 ms = string(margin)
driftcheck freeze using ref_m21
drop ms
* differences now - reference: -.08 -.07 -.06 -.05 -.04 -.03 +.01 +.02 on
* rows 1-8; rows 9-10 change answer and lose a lot of margin
replace margin = margin + cond(id <= 6, -(0.09 - id/100), cond(id == 7, 0.01, 0.02)) if id <= 8
replace ans = "b" if id >= 9
replace margin = margin - 0.9 if id >= 9
set obs 11
replace id = 11 in 11
replace ans = "a" in 11
replace margin = 5 in 11
local z = (3 - 8*9/4) / sqrt(8*9*17/24)
driftcheck labels ans using ref_m21, id(id) minagree(0.5) margin(margin)
_eq r(margin_p) `=normal(`z')' 1e-9
assert r(margin_p) < 0.05 & r(warnings) == 1
generate double ms = margin
capture driftcheck labels ans using ref_m21, id(id) minagree(0.5) margin(ms)
assert _rc == 109
drop ms
rename margin margin_now
set varabbrev on
capture driftcheck labels ans using ref_m21, id(id) minagree(0.5) margin(margin)
local rc = _rc
set varabbrev off
assert `rc' == 109
rename margin_now margin
foreach a in 0 0.5 -0.1 1 {
    capture driftcheck labels ans using ref_m21, id(id) minagree(0.5) margin(margin) alpha(`a')
    assert _rc == 198
}

* ==============================================================================
* Test silent-22: each setting alone, and prompt hashing by content
* verifies one warning each for fingerprint(), temperature(), seed(), and an
* llm() that differs only in case, and that a prompt file with another name
* but the frozen contents gives no warning
* ==============================================================================
display as text "{hline 70}"
display as text "TEST silent-22: settings one at a time"
tempname pf3
file open `pf3' using prompt_copy.txt, write text replace
file write `pf3' "Classify the barrier in the note as transport, childcare, or schedule." _n
file close `pf3'
_sha file "prompt_copy.txt"
use ref_a, clear
assert "`: char _dta[driftcheck_prompt]'" == "`r(h)'"
use ref_a_copy, clear
drop gold holdout canary
driftcheck labels ans using ref_a, id(id) minagree(0.5) prompt("prompt_copy.txt")
assert r(warnings) == 0
driftcheck labels ans using ref_a, id(id) minagree(0.5) fingerprint("fp_abd")
assert r(warnings) == 1
driftcheck labels ans using ref_a, id(id) minagree(0.5) temperature("0.2")
assert r(warnings) == 1
driftcheck labels ans using ref_a, id(id) minagree(0.5) seed("43")
assert r(warnings) == 1
driftcheck labels ans using ref_a, id(id) minagree(0.5) llm("Model-2026-01-01")
assert r(warnings) == 1

* ==============================================================================
* Test silent-23: log() on a passing run, a new file, and a name with a space
* verifies the two header lines, status "pass", statistic "agree=1.0000",
* n = 40, empty llm and fingerprint fields, the detail text, and the
* hash against Python's hashlib
* ==============================================================================
display as text "{hline 70}"
display as text "TEST silent-23: log() pass line"
capture erase "my ledger.log"
use ref_a_copy, clear
drop gold holdout canary
driftcheck labels ans using ref_a, id(id) minagree(0.5) gold(gold) log("my ledger.log")
assert r(warnings) == 0
confirm file "my ledger.log"
python:
import hashlib
from sfi import Macro
L = [l.rstrip("\n") for l in open("my ledger.log", encoding="utf-8")]
ok = len(L) == 3 and L[0].startswith("# driftcheck log") and L[1].split("\t")[0] == "# seq" and len(L[1].split("\t")) == 12
x = L[2].split("\t")
ok = ok and len(x) == 12 and x[0] == "1" and x[2] == "labels ans" and x[3] == "ref_a.dta"
ok = ok and x[4] == "" and x[5] == "" and x[6] == "40" and x[7] == "agree=1.0000" and x[8] == "pass"
ok = ok and x[9] == "changed=0 missing=0 warnings=0" and x[10] == "start"
ok = ok and hashlib.sha256("\t".join(x[:11]).encode("utf-8")).hexdigest() == x[11]
Macro.setLocal("pyok", "1" if ok else "0")
end
assert `pyok' == 1

* ==============================================================================
* Test silent-24: varabbrev on does not change which variables are used
* verifies gold(g) uses g, not g2, and holdout(hold) with only hold_x in the
* reference is refused with r(111), with varabbrev on
* ==============================================================================
display as text "{hline 70}"
display as text "TEST silent-24: varabbrev on"
clear
set obs 6
generate int id = _n
generate str1 ans = "x"
generate str1 g2 = "z"
generate str1 g = cond(id <= 3, "x", "y")
generate byte hold_x = id > 3
driftcheck freeze using ref_v25
drop g g2 hold_x
set varabbrev on
capture noisily driftcheck labels ans using ref_v25, id(id) minagree(0.5) gold(g)
local rc1 = _rc
local gn = r(gold_now)
capture driftcheck labels ans using ref_v25, id(id) minagree(0.5) holdout(hold)
local rc2 = _rc
set varabbrev off
assert `rc1' == 0
_eq `gn' 0.5
assert `rc2' == 111

* ==============================================================================
* Test silent-25: a canary row dropped from the rerun counts as failed
* verifies canary_failed counts a canary row that is in the reference but not
* in the data now (the main table counts it as missing), as the help says
* any change on a canary row is a warning
* ==============================================================================
display as text "{hline 70}"
display as text "TEST silent-25: dropped canary row"
use ref_c20, clear
drop if id == 3
driftcheck labels ans using ref_c20, id(id) minagree(0.5) canary(can)
assert r(missing) == 1
* BUG: canary() ignores canary rows dropped from the data now (_merge == 3 filter)
assert r(canary_failed) == 1
assert r(warnings) == 1

* ==============================================================================
* Test silent-26: one flag variable named in two options
* verifies holdout(flag) canary(flag) together give the same results as each
* option alone
* ==============================================================================
display as text "{hline 70}"
display as text "TEST silent-26: one variable in two options"
use ref_c20, clear
replace ans = "c" if id == 4
driftcheck labels ans using ref_c20, id(id) minagree(0.5) holdout(can)
local ah24 = r(agree_holdout)
local aw24 = r(agree_working)
_eq `ah24' 0.75
* BUG: a variable named in two silent options fails with r(111) (renamed twice)
driftcheck labels ans using ref_c20, id(id) minagree(0.5) holdout(can) canary(can)
_eq r(agree_holdout) `ah24'
_eq r(agree_working) `aw24'
assert r(canary_failed) == 1

* ==============================================================================
* Test silent-27: long variable names in the silent options
* verifies that a 30-character gold() name works (the reference copy is
* renamed with a prefix inside the ado)
* ==============================================================================
display as text "{hline 70}"
display as text "TEST silent-27: long variable names"
use ref_n, clear
rename gold gold_answer_checked_by_a_person
driftcheck freeze using ref_long
drop gold_answer_checked_by_a_person
* BUG: gold() fails on names longer than 27 characters (_dcr_ prefix)
capture noisily driftcheck labels code using ref_long, id(id) minagree(0.1) gold(gold_answer_checked_by_a_person)
assert _rc == 0
_eq r(gold_ref) 5/6

display as result "BATTERY silent PASSED"
