* ==============================================================================
* battery_scorecard.do: test battery for the driftcheck scorecard
*   (driftcheck VARNAME using ..., driftcheck scorecard VARNAME using ...)
* What it tests: labels mode and values mode, every scorecard option
* (minagree alpha level tolerance digits gold holdout canary gap margin prob
* llm fingerprint temperature seed prompt allowunsigned saving nostop log),
* the 13 rows of labels mode and the 6 rows of values mode, the status of each
* row against independent calculations (cii, kap, symmetry, signrank,
* binomial, hypergeometric, chi-squared and Brier formulas), saving() to
* .xlsx/.csv/.dta, r(stops) and r(warnings), stop with r(9) against nostop,
* the hash-chained log, error codes, and the wrapping of long results.
* Run from any scratch directory:
*   stata-mp -b do battery_scorecard.do "<package folder>"
* Judge by the log: it ends with "BATTERY scorecard PASSED", and it has no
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
global dcw "`tf'_scorecard"
mkdir "$dcw"
cd "$dcw"
copy "$pkgroot/driftcheck_key.csv" key.csv
copy "$pkgroot/driftcheck_rerun.csv" rerun.csv

* --- helpers -------------------------------------------------------------------
* scrow FILE CHECK: the result and status of one row of a saved scorecard
capture program drop scrow
program define scrow, rclass
    args file check
    preserve
    quietly use `"`file'"', clear
    quietly generate long _i = _n
    quietly summarize _i if check == `"`check'"', meanonly
    if r(N) != 1 {
        display as error `"scorecard row "`check'" found `r(N)' times"'
        exit 9
    }
    local i = r(min)
    return local result = result[`i']
    return local status = status[`i']
    return scalar row = `i'
    restore
end

* scstatus FILE: all statuses of a saved scorecard, in order, in r(list)
capture program drop scstatus
program define scstatus, rclass
    args file
    preserve
    quietly use `"`file'"', clear
    local s ""
    forvalues i = 1/`=_N' {
        local s `"`s' `=status[`i']'"'
    }
    return local list = strtrim(`"`s'"')
    return scalar N = _N
    restore
end

* readtable LOGFILE: load the table lines (those with |) of a text log
capture program drop readtable
program define readtable
    args logfile
    clear
    mata: _bl = cat(st_local("logfile"))
    mata: _bl = select(_bl, strpos(_bl, "|") :> 0)
    mata: st_addobs(rows(_bl))
    mata: (void) st_addvar("strL", "line")
    mata: st_sstore(., 1, _bl)
    mata: mata drop _bl
end

* the 13 rows of labels mode and the 6 rows of values mode, in order
global labrows `""Reference file" "Agreement" "Below replicate runs?" "Too stable (cache)?" "Kappa and AC1" "Changes lean one way?" "Change rate, upper bound" "Accuracy on gold answers" "Sealed holdout" "Canary rows" "Less sure of same answers?" "Calibration (Brier)" "LLM settings""'
global valrows `""Reference file" "Values within tolerance" "More values end in 0 or 5?" "Final digits even?" "First digits fit Benford?" "LLM settings""'

* --- references used by several tests ----------------------------------------
* key_ref: the 20 checked codes, with settings
import delimited using key.csv, clear varnames(1)
keep id barrier
driftcheck freeze using key_ref, llm("gpt-x-2026-01-01") fingerprint("fp_abc") ///
    temperature("0") seed("42") prompt("Classify the barrier.") replace
* plain_ref: the same codes, no settings stored
driftcheck freeze using plain_ref, replace
* sil_ref: the codes with gold, holdout, canary, margin, and prob
generate gold = barrier
replace gold = "other" if id == 4
generate byte holdout = id > 15
generate byte canary = inlist(id, 11, 12)
generate double margin = 0.9
generate double prob = 0.9
driftcheck freeze using sil_ref, replace
* band_ref: three replicate runs at freeze
import delimited using key.csv, clear varnames(1)
keep id barrier
generate rep1 = barrier
replace rep1 = "other" if inlist(id, 2, 5)
generate rep2 = barrier
replace rep2 = "other" if inlist(id, 2, 6, 9)
generate rep3 = barrier
replace rep3 = "none" if inlist(id, 1, 3, 7, 8)
driftcheck freeze using band_ref, answer(barrier) replicates(rep1 rep2 rep3) replace
* p0 by hand: mean share of the 20 rows on which each run matches barrier
* (rep1 changes only id 2, because id 5 is already "other")
local p0 = ((20 - 1) + (20 - 3) + (20 - 4)) / 60
assert reldif(r(band_p), `p0') < 1e-12
global p0 = `p0'
* the rerun, merged by hand with the reference for independent calculations
import delimited using rerun.csv, clear varnames(1) stringcols(2)
rename barrier now
merge 1:1 id using key_ref, keepusing(barrier) nogenerate
rename barrier ref
save handmerge, replace

* ==============================================================================
* Test scorecard-1: the three ways to call the scorecard give the same table
* ==============================================================================
* verifies: driftcheck VAR, driftcheck scorecard VAR, the 13 rows in order
display as text "{hline 70}"
display as text "TEST scorecard-1: dispatch and the 13 rows"
import delimited using rerun.csv, clear varnames(1) stringcols(2)
driftcheck barrier using key_ref, id(id) minagree(0.5) nostop saving(sc_a.dta, replace)
local s1 = r(stops)
local w1 = r(warnings)
driftcheck scorecard barrier using key_ref, id(id) minagree(0.5) nostop saving(sc_b.dta, replace)
assert r(stops) == `s1' & r(warnings) == `w1'
* the reference may be named with its .dta extension
driftcheck scorecard barrier using key_ref.dta, id(id) minagree(0.5) nostop saving(sc_c.dta, replace)
assert r(stops) == `s1' & r(warnings) == `w1'
use sc_a, clear
assert _N == 13
confirm string variable check result status
capture confirm variable order
assert _rc == 111
local i 0
foreach c of global labrows {
    local ++i
    assert check[`i'] == "`c'"
}
cf _all using sc_b
cf _all using sc_c
* every status is one of the five documented values
assert inlist(status, "pass", "warn", "stop", "info", "-")
* the data in memory are left alone
import delimited using rerun.csv, clear varnames(1) stringcols(2)
datasignature
local before "`r(datasignature)'"
driftcheck barrier using key_ref, id(id) minagree(0.5) nostop
datasignature
assert "`r(datasignature)'" == "`before'"
* an empty call and a bare comma are errors
capture driftcheck
assert _rc == 100
capture driftcheck , id(id)
assert _rc == 198

* ==============================================================================
* Test scorecard-2: the Agreement row against cii (Wilson), and minagree()
* ==============================================================================
* verifies: 16 of 20, Wilson CI from cii, stop below minagree, r(stops)
display as text "{hline 70}"
display as text "TEST scorecard-2: agreement and minagree()"
use handmerge, clear
* a missing answer now counts against agreement
count if now == ref & trim(now) != ""
local k = r(N)
assert `k' == 16
cii proportions 20 `k', wilson
local exp = "`k' of 20 same (" + strofreal(100*`k'/20, "%5.1f") + "%; CI " + ///
    strofreal(100*r(lb), "%5.1f") + " to " + strofreal(100*r(ub), "%5.1f") + "%)"
assert `"`exp'"' == "16 of 20 same (80.0%; CI 58.4 to 91.9%)"
import delimited using rerun.csv, clear varnames(1) stringcols(2)
driftcheck barrier using key_ref, id(id) minagree(0.95) nostop saving(sc.dta, replace)
assert r(stops) == 1
scrow sc.dta "Agreement"
assert `"`r(result)'"' == `"`exp'; minimum 0.950"'
assert "`r(status)'" == "stop"
* minagree() at the boundary: 16/20 = 0.8 meets minagree(0.8)
driftcheck barrier using key_ref, id(id) minagree(0.8) saving(sc.dta, replace)
assert r(stops) == 0
scrow sc.dta "Agreement"
assert "`r(status)'" == "pass"
assert `"`r(result)'"' == `"`exp'; minimum 0.800"'
capture driftcheck barrier using key_ref, id(id) minagree(0.8001)
assert _rc == 9
assert r(stops) == 1
* minagree(0) and minagree(1) are allowed
driftcheck barrier using key_ref, id(id) minagree(0) saving(sc.dta, replace)
assert r(stops) == 0
capture driftcheck barrier using key_ref, id(id) minagree(1)
assert _rc == 9

* ==============================================================================
* Test scorecard-3: stop gives r(9) with its message; nostop does not
* ==============================================================================
* verifies: r(9), the final message, r() kept after the stop, saving() before it
display as text "{hline 70}"
display as text "TEST scorecard-3: stop and nostop"
import delimited using rerun.csv, clear varnames(1) stringcols(2)
capture erase stopped.dta
log using stopmsg.log, text replace name(stopmsg)
capture noisily driftcheck barrier using key_ref, id(id) minagree(0.95) saving(stopped.dta)
local rc = _rc
local st1 = r(stops)
local wn1 = r(warnings)
log close stopmsg
assert `rc' == 9
* results stay in r() after the stop (the help file says so)
assert `st1' == 1
assert `wn1' == 0
* the table was saved before the run stopped
confirm file stopped.dta
mata: _m = cat("stopmsg.log")
mata: st_numscalar("_hit", sum(_m :== "driftcheck stops: 1 check(s) failed; driftcheck labels shows the rows"))
mata: st_numscalar("_foot", sum(_m :== "stop: 1   warn: 0   (- marks a check that needs an option; see help driftcheck)"))
mata: mata drop _m
assert scalar(_hit) == 1
assert scalar(_foot) == 1
* nostop: same stops counted, no error, no stop message
log using stopmsg2.log, text replace name(stopmsg2)
driftcheck barrier using key_ref, id(id) minagree(0.95) nostop
local rc = _rc
local st1 = r(stops)
log close stopmsg2
assert `rc' == 0
assert `st1' == 1
mata: _m = cat("stopmsg2.log")
mata: st_numscalar("_hit", sum(strpos(_m, "driftcheck stops:") :> 0))
mata: mata drop _m
assert scalar(_hit) == 0
* warnings alone never stop the run: settings that differ give warn only
driftcheck barrier using key_ref, id(id) minagree(0.5) llm("gpt-x-2026-06-01")
assert r(stops) == 0
assert r(warnings) == 1

* ==============================================================================
* Test scorecard-4: Kappa and AC1 against kap and Gwet's formula
* ==============================================================================
* verifies: numeric codes with value labels, kappa from kap, AC1 by hand
display as text "{hline 70}"
display as text "TEST scorecard-4: kappa and AC1"
* numeric codes with value labels, built by hand
* (import delimited, clear drops label definitions, so define after it)
import delimited using key.csv, clear varnames(1)
keep id barrier
label define bar 1 "transport" 2 "childcare" 3 "schedule" 4 "none" 5 "other"
encode barrier, generate(bcode) label(bar)
drop barrier
driftcheck freeze using num_ref, replace
import delimited using rerun.csv, clear varnames(1) stringcols(2)
label define bar 1 "transport" 2 "childcare" 3 "schedule" 4 "none" 5 "other"
encode barrier, generate(bcode) label(bar)
assert bcode == 1 if barrier == "transport"
assert bcode == 5 if barrier == "other"
drop barrier
save num_now, replace
* independent: kap and AC1 over rows answered both times
rename bcode cnow
merge 1:1 id using num_ref, nogenerate
rename bcode cref
keep if !missing(cnow, cref)
assert _N == 19
kap cref cnow
local kap = r(kappa)
count if cref == cnow
local pa = r(N) / _N
local pe 0
forvalues c = 1/5 {
    count if cref == `c'
    local p1 = r(N) / _N
    count if cnow == `c'
    local p2 = r(N) / _N
    local pe = `pe' + ((`p1' + `p2') / 2) * (1 - (`p1' + `p2') / 2)
}
local pe = `pe' / 4
local ac1 = (`pa' - `pe') / (1 - `pe')
use num_now, clear
driftcheck bcode using num_ref, id(id) minagree(0.5) saving(sc.dta, replace)
scrow sc.dta "Kappa and AC1"
assert `"`r(result)'"' == "kappa " + strofreal(`kap', "%5.3f") + ", AC1 " + strofreal(`ac1', "%5.3f")
assert "`r(status)'" == "info"
* the string version gives the same row
import delimited using rerun.csv, clear varnames(1) stringcols(2)
driftcheck barrier using key_ref, id(id) minagree(0.5) saving(sc2.dta, replace)
scrow sc2.dta "Kappa and AC1"
assert `"`r(result)'"' == "kappa " + strofreal(`kap', "%5.3f") + ", AC1 " + strofreal(`ac1', "%5.3f")

* ==============================================================================
* Test scorecard-5: Stuart-Maxwell row against symmetry, and alpha()
* ==============================================================================
* verifies: p from symmetry; alpha() just above p gives warn, just below pass
display as text "{hline 70}"
display as text "TEST scorecard-5: Stuart-Maxwell and alpha()"
* a rerun in which many codes move to "other" (5)
use num_now, clear
replace bcode = 5 if inlist(id, 1, 2, 3, 4, 6, 7, 8, 9, 12, 13)
save num_lean, replace
rename bcode cnow
merge 1:1 id using num_ref, nogenerate
rename bcode cref
keep if !missing(cnow, cref)
symmetry cref cnow
local psm = r(p_sm)
assert `psm' < 0.4
use num_lean, clear
driftcheck bcode using num_ref, id(id) minagree(0) alpha(`=`psm' + 0.001') saving(sc.dta, replace)
assert r(warnings) == 1
scrow sc.dta "Changes lean one way?"
assert `"`r(result)'"' == "Stuart-Maxwell p = " + strofreal(`psm', "%5.3f")
assert "`r(status)'" == "warn"
driftcheck bcode using num_ref, id(id) minagree(0) alpha(`=`psm' - 0.001') saving(sc.dta, replace)
assert r(warnings) == 0
scrow sc.dta "Changes lean one way?"
assert "`r(status)'" == "pass"
* default alpha(0.05)
driftcheck bcode using num_ref, id(id) minagree(0) saving(sc.dta, replace)
scrow sc.dta "Changes lean one way?"
assert "`r(status)'" == cond(`psm' < 0.05, "warn", "pass")
* alpha() out of range
capture driftcheck bcode using num_ref, id(id) minagree(0) alpha(0.5)
assert _rc == 198
capture driftcheck bcode using num_ref, id(id) minagree(0) alpha(0)
assert _rc == 198

* ==============================================================================
* Test scorecard-6: change-rate bound against cii exact, and level()
* ==============================================================================
* verifies: 1 - lower limit of a one-sided exact interval; level(90) changes CI
display as text "{hline 70}"
display as text "TEST scorecard-6: change-rate bound and level()"
cii proportions 20 16, exact level(90)
local b95 = 1 - r(lb)
cii proportions 20 16, exact level(80)
local b90 = 1 - r(lb)
cii proportions 20 16, wilson level(90)
local lb90 = r(lb)
local ub90 = r(ub)
import delimited using rerun.csv, clear varnames(1) stringcols(2)
driftcheck barrier using key_ref, id(id) minagree(0.5) saving(sc.dta, replace)
scrow sc.dta "Change rate, upper bound"
assert `"`r(result)'"' == strofreal(100*`b95', "%5.1f") + "% (one-sided exact bound)"
assert "`r(status)'" == "info"
driftcheck barrier using key_ref, id(id) minagree(0.5) level(90) saving(sc.dta, replace)
scrow sc.dta "Change rate, upper bound"
assert `"`r(result)'"' == strofreal(100*`b90', "%5.1f") + "% (one-sided exact bound)"
scrow sc.dta "Agreement"
assert `"`r(result)'"' == "16 of 20 same (80.0%; CI " + strofreal(100*`lb90', "%5.1f") + ///
    " to " + strofreal(100*`ub90', "%5.1f") + "%); minimum 0.500"
capture driftcheck barrier using key_ref, id(id) minagree(0.5) level(5)
assert _rc == 198
* all agree: the bound is 1 - 0.05^(1/N), 13.9% with 20 rows
import delimited using key.csv, clear varnames(1)
keep id barrier
driftcheck barrier using key_ref, id(id) minagree(1) saving(sc.dta, replace)
assert r(stops) == 0 & r(warnings) == 0
scrow sc.dta "Change rate, upper bound"
assert `"`r(result)'"' == strofreal(100*(1 - 0.05^(1/20)), "%5.1f") + "% (one-sided exact bound)"
assert `"`r(result)'"' == "13.9% (one-sided exact bound)"
scrow sc.dta "Changes lean one way?"
assert `"`r(result)'"' == "no changed answers"
assert "`r(status)'" == "pass"
scrow sc.dta "Kappa and AC1"
assert `"`r(result)'"' == "kappa 1.000, AC1 1.000"

* ==============================================================================
* Test scorecard-7: gold, holdout, canary, margin, prob, and gap()
* ==============================================================================
* verifies: each row's numbers by hand, statuses, gap() moves the holdout row
display as text "{hline 70}"
display as text "TEST scorecard-7: gold, holdout, canary, margin, prob, gap()"
import delimited using rerun.csv, clear varnames(1) stringcols(2)
generate double margin = cond(id <= 10, 0.5, 0.9)
generate double prob = 0.9
save sil_now, replace
* independent calculations
rename (barrier margin prob) (now mnow pnow)
merge 1:1 id using sil_ref, nogenerate
count if now == gold & trim(now) != ""
local gnow = r(N) / 20
count if barrier == gold
local gref = r(N) / 20
count if holdout == 1 & now == barrier
local ah = r(N) / 5
count if holdout == 0 & now == barrier
local aw = r(N) / 15
assert reldif(`ah', 3/5) < 1e-12 & reldif(`aw', 13/15) < 1e-12
count if canary == 1 & now != barrier
local ncf = r(N)
generate double bn = (pnow - (now == gold))^2
generate double br = (prob - (barrier == gold))^2
summarize bn, meanonly
local brn = r(mean)
summarize br, meanonly
local brr = r(mean)
signrank mnow = margin if now == barrier
local pm = normal(r(z))
assert `pm' < 0.05
use sil_now, clear
driftcheck barrier using sil_ref, id(id) minagree(0.5) gold(gold) holdout(holdout) ///
    canary(canary) margin(margin) prob(prob) saving(sc.dta, replace)
* warnings: gold falls by 0.2 > gap, holdout gap, canary, margin, Brier
local nw = (`gref' - `gnow' > 0.10) + (`aw' - `ah' > 0.10) + (`ncf' > 0) + (`pm' < 0.05) + (`brn' > `brr' + 0.05)
assert r(warnings) == `nw'
assert r(stops) == 0
scrow sc.dta "Accuracy on gold answers"
assert `"`r(result)'"' == "now " + strofreal(`gnow', "%5.3f") + ", reference " + strofreal(`gref', "%5.3f")
assert "`r(status)'" == cond(`gref' - `gnow' > 0.10, "warn", "pass")
scrow sc.dta "Sealed holdout"
assert `"`r(result)'"' == "holdout " + strofreal(`ah', "%5.3f") + ", other rows " + strofreal(`aw', "%5.3f")
assert "`r(status)'" == "warn"
scrow sc.dta "Canary rows"
assert `"`r(result)'"' == "`ncf' failed"
assert "`r(status)'" == "warn"
scrow sc.dta "Less sure of same answers?"
assert `"`r(result)'"' == "signed-rank p = " + strofreal(`pm', "%5.3f")
assert "`r(status)'" == "warn"
scrow sc.dta "Calibration (Brier)"
assert `"`r(result)'"' == "now " + strofreal(`brn', "%6.4f") + ", reference " + strofreal(`brr', "%6.4f")
assert "`r(status)'" == cond(`brn' > `brr' + 0.05, "warn", "pass")
* gap(0.3): the holdout gap of 0.267 and the gold drop of 0.2 no longer warn
driftcheck barrier using sil_ref, id(id) minagree(0.5) gold(gold) holdout(holdout) ///
    canary(canary) margin(margin) prob(prob) gap(0.3) saving(sc.dta, replace)
assert r(warnings) == `nw' - (`aw' - `ah' > 0.10) - (`gref' - `gnow' > 0.10)
scrow sc.dta "Sealed holdout"
assert "`r(status)'" == "pass"
scrow sc.dta "Accuracy on gold answers"
assert "`r(status)'" == "pass"
* margins that rose: the one-sided test does not warn
replace margin = 0.95
driftcheck barrier using sil_ref, id(id) minagree(0.5) margin(margin) saving(sc.dta, replace)
scrow sc.dta "Less sure of same answers?"
assert "`r(status)'" == "pass"
replace margin = 0.9
* no canary failed: all canary rows the same
replace barrier = "transport" if id == 11
driftcheck barrier using sil_ref, id(id) minagree(0.5) canary(canary) saving(sc.dta, replace)
scrow sc.dta "Canary rows"
assert `"`r(result)'"' == "0 failed"
assert "`r(status)'" == "pass"
* prob() without gold() is an error
capture driftcheck barrier using sil_ref, id(id) minagree(0.5) prob(prob)
assert _rc == 198
* a margin() variable that is a string is an error
use sil_now, clear
generate smargin = "x"
capture driftcheck barrier using sil_ref, id(id) minagree(0.5) margin(smargin)
assert _rc == 111

* ==============================================================================
* Test scorecard-8: the LLM settings row
* ==============================================================================
* verifies: none given, all the same, one differs, all five differ, prompt file
display as text "{hline 70}"
display as text "TEST scorecard-8: llm fingerprint temperature seed prompt"
import delimited using rerun.csv, clear varnames(1) stringcols(2)
driftcheck barrier using key_ref, id(id) minagree(0.5) saving(sc.dta, replace)
scrow sc.dta "LLM settings"
assert `"`r(result)'"' == "not checked; add llm(), prompt()" & "`r(status)'" == "-"
driftcheck barrier using key_ref, id(id) minagree(0.5) llm("gpt-x-2026-01-01") ///
    fingerprint("fp_abc") temperature("0") seed("42") prompt("Classify the barrier.") ///
    saving(sc.dta, replace)
assert r(warnings) == 0
scrow sc.dta "LLM settings"
assert `"`r(result)'"' == "same as at freeze" & "`r(status)'" == "pass"
foreach c in llm fingerprint temperature seed prompt {
    driftcheck barrier using key_ref, id(id) minagree(0.5) `c'("changed value") saving(sc.dta, replace)
    assert r(warnings) == 1
    scrow sc.dta "LLM settings"
    assert `"`r(result)'"' == "changed: `c'" & "`r(status)'" == "warn"
}
driftcheck barrier using key_ref, id(id) minagree(0.5) llm("a") fingerprint("b") ///
    temperature("0.7") seed("7") prompt("Another prompt.") saving(sc.dta, replace)
assert r(warnings) == 1
scrow sc.dta "LLM settings"
assert `"`r(result)'"' == "changed: llm fingerprint temperature seed prompt"
* a prompt file: its hash is stored, so an edited file is a change
tempname fh
file open `fh' using prompt.txt, write text replace
file write `fh' "Classify the barrier in each note." _n
file close `fh'
import delimited using key.csv, clear varnames(1)
keep id barrier
driftcheck freeze using pfile_ref, prompt("prompt.txt") replace
import delimited using rerun.csv, clear varnames(1) stringcols(2)
driftcheck barrier using pfile_ref, id(id) minagree(0.5) prompt("prompt.txt") saving(sc.dta, replace)
scrow sc.dta "LLM settings"
assert `"`r(result)'"' == "same as at freeze"
file open `fh' using prompt.txt, write text replace
file write `fh' "Classify the barrier in each case note." _n
file close `fh'
driftcheck barrier using pfile_ref, id(id) minagree(0.5) prompt("prompt.txt") saving(sc.dta, replace)
scrow sc.dta "LLM settings"
assert `"`r(result)'"' == "changed: prompt" & "`r(status)'" == "warn"

* ==============================================================================
* Test scorecard-9: replicate runs: Agreement info, p_low, too stable
* ==============================================================================
* verifies: p values by the binomial; stop below the band; warn when too stable
display as text "{hline 70}"
display as text "TEST scorecard-9: replicate runs"
local p0 = $p0
* the rerun: 16 of 20
local plow = binomial(20, 16, `p0')
local phigh = binomialtail(20, 16, `p0')
import delimited using rerun.csv, clear varnames(1) stringcols(2)
driftcheck barrier using band_ref, id(id) nostop saving(sc.dta, replace)
scrow sc.dta "Agreement"
assert `"`r(result)'"' == "16 of 20 same (80.0%; CI 58.4 to 91.9%)" & "`r(status)'" == "info"
scrow sc.dta "Below replicate runs?"
assert `"`r(result)'"' == "p = " + strofreal(`plow', "%6.4f") + " against 3 runs, mean " + strofreal(`p0', "%5.3f")
assert "`r(status)'" == cond(`plow' < 0.05, "stop", "pass")
scrow sc.dta "Too stable (cache)?"
assert `"`r(result)'"' == "p = " + strofreal(`phigh', "%6.4f")
assert "`r(status)'" == cond(`phigh' < 0.05, "warn", "pass")
* alpha() just above p_low turns the row to stop
driftcheck barrier using band_ref, id(id) nostop alpha(`=`plow' + 0.001') saving(sc.dta, replace)
assert r(stops) == 1
scrow sc.dta "Below replicate runs?"
assert "`r(status)'" == "stop"
capture driftcheck barrier using band_ref, id(id) alpha(`=`plow' + 0.001')
assert _rc == 9
* identical answers: P(X >= 20) = p0^20 = 0.057; it warns at alpha(0.1),
* not at the default 0.05
import delimited using key.csv, clear varnames(1)
keep id barrier
assert `p0'^20 > 0.05 & `p0'^20 < 0.1
driftcheck barrier using band_ref, id(id) saving(sc.dta, replace)
assert r(stops) == 0 & r(warnings) == 0
scrow sc.dta "Too stable (cache)?"
assert "`r(status)'" == "pass"
driftcheck barrier using band_ref, id(id) alpha(0.1) saving(sc.dta, replace)
assert r(stops) == 0 & r(warnings) == 1
scrow sc.dta "Too stable (cache)?"
assert `"`r(result)'"' == "p = " + strofreal(`p0'^20, "%6.4f") & "`r(status)'" == "warn"
* none agree: P(X <= 0) = (1 - p0)^20; the run stops
replace barrier = "nothing like it"
capture driftcheck barrier using band_ref, id(id) saving(sc.dta, replace)
assert _rc == 9
scrow sc.dta "Below replicate runs?"
assert `"`r(result)'"' == "p = " + strofreal((1 - `p0')^20, "%6.4f") + " against 3 runs, mean " + strofreal(`p0', "%5.3f")
assert "`r(status)'" == "stop"
scrow sc.dta "Agreement"
assert substr(`"`r(result)'"', 1, 21) == "0 of 20 same (0.0%; C"
* minagree() and replicates() together: both rows can stop
import delimited using rerun.csv, clear varnames(1) stringcols(2)
driftcheck barrier using band_ref, id(id) minagree(0.9) nostop saving(sc.dta, replace)
assert r(stops) == 1 + (`plow' < 0.05)
scrow sc.dta "Agreement"
assert "`r(status)'" == "stop"

* ==============================================================================
* Test scorecard-10: error paths
* ==============================================================================
* verifies: the codes for each misuse
display as text "{hline 70}"
display as text "TEST scorecard-10: errors"
import delimited using rerun.csv, clear varnames(1) stringcols(2)
* no minagree() and no replicates at freeze
capture driftcheck barrier using key_ref, id(id)
assert _rc == 198
capture driftcheck barrier using key_ref, id(id) minagree(1.5)
assert _rc == 198
capture driftcheck barrier using key_ref, id(id) minagree(-0.5)
assert _rc == 198
* id() is required
capture driftcheck barrier using key_ref, minagree(0.5)
assert _rc == 198
* a reference that does not exist
capture driftcheck barrier using no_such_ref, id(id) minagree(0.5)
assert _rc == 601
* id() not unique in memory
preserve
replace id = 1 in 2
capture driftcheck barrier using key_ref, id(id) minagree(0.5)
assert _rc == 459
restore
* the variable is not in the reference
generate barrier2 = barrier
capture driftcheck barrier2 using key_ref, id(id) minagree(0.5)
assert _rc == 111
* string now, numeric in the reference
use num_now, clear
decode bcode, generate(scode)
drop bcode
rename scode bcode
capture driftcheck bcode using num_ref, id(id) minagree(0.5)
assert _rc == 109
* these checks assume varabbrev off (abbreviations refused); keep the
* caller's setting and restore it afterward
local _va = c(varabbrev)
quietly set varabbrev off
* varabbrev: bar is not barrier
import delimited using rerun.csv, clear varnames(1) stringcols(2)
capture driftcheck bar using key_ref, id(id) minagree(0.5)
assert _rc == 198
capture driftcheck scorecard bar using key_ref, id(id) minagree(0.5)
assert _rc == 111
capture driftcheck barrier using key_ref, id(i) minagree(0.5)
assert _rc == 111
quietly set varabbrev `_va'
* values mode: tolerance() below zero
clear
set obs 5
generate id = _n
generate double x = _n
driftcheck freeze using tiny_ref, replace
capture driftcheck x using tiny_ref, id(id) values tolerance(-1)
assert _rc == 198
* an unknown option
capture driftcheck x using tiny_ref, id(id) values bogus
assert _rc == 198

* ==============================================================================
* Test scorecard-11: an edited reference and an unsigned one
* ==============================================================================
* verifies: one stop row and r(9); allowunsigned turns the unsigned row to warn
display as text "{hline 70}"
display as text "TEST scorecard-11: edited and unsigned references"
use key_ref, clear
replace barrier = "other" in 1
save edited_ref, replace
import delimited using rerun.csv, clear varnames(1) stringcols(2)
capture driftcheck barrier using edited_ref, id(id) minagree(0.5) saving(sc.dta, replace)
assert _rc == 9
assert r(stops) == 1 & r(warnings) == 0
use sc, clear
assert _N == 1
assert check[1] == "Reference file" & result[1] == "edited after it was frozen" & status[1] == "stop"
* allowunsigned does not excuse an edited reference
import delimited using rerun.csv, clear varnames(1) stringcols(2)
capture driftcheck barrier using edited_ref, id(id) minagree(0.5) allowunsigned
assert _rc == 9
* an unsigned reference: a plain Stata dataset
import delimited using key.csv, clear varnames(1)
keep id barrier
save unsigned_ref, replace
import delimited using rerun.csv, clear varnames(1) stringcols(2)
capture driftcheck barrier using unsigned_ref, id(id) minagree(0.5) saving(sc.dta, replace)
assert _rc == 9
use sc, clear
assert _N == 1
assert result[1] == "no data signature; edits cannot be detected" & status[1] == "stop"
import delimited using rerun.csv, clear varnames(1) stringcols(2)
driftcheck barrier using unsigned_ref, id(id) minagree(0.5) allowunsigned saving(sc.dta, replace)
assert r(stops) == 0
scstatus sc.dta
assert r(N) == 13
assert word("`r(list)'", 1) == "warn"
scrow sc.dta "Reference file"
assert `"`r(result)'"' == "no data signature; edits cannot be detected"

* ==============================================================================
* Test scorecard-12: saving() to .xlsx, .csv, .dta, and with replace
* ==============================================================================
* verifies: rows and columns of each file; replace; refusal without replace
display as text "{hline 70}"
display as text "TEST scorecard-12: saving()"
foreach f in sv.xlsx sv.csv sv.dta sv2.dta "my score.csv" sv.xls {
    capture erase `"`f'"'
}
import delimited using rerun.csv, clear varnames(1) stringcols(2)
driftcheck barrier using key_ref, id(id) minagree(0.95) nostop saving(sv.xlsx)
driftcheck barrier using key_ref, id(id) minagree(0.95) nostop saving(sv.csv)
driftcheck barrier using key_ref, id(id) minagree(0.95) nostop saving(sv.dta)
* no extension: a Stata dataset
driftcheck barrier using key_ref, id(id) minagree(0.95) nostop saving(sv2)
confirm file sv2.dta
* a file name with a space
driftcheck barrier using key_ref, id(id) minagree(0.95) nostop saving("my score.csv")
confirm file "my score.csv"
* .xls is written by export excel too
driftcheck barrier using key_ref, id(id) minagree(0.95) nostop saving(sv.xls)
confirm file sv.xls
use sv, clear
assert _N == 13
describe, varlist
assert "`r(varlist)'" == "check result status"
tempfile dta
save `dta'
import excel using sv.xlsx, firstrow clear allstring
assert _N == 13
describe, varlist
assert "`r(varlist)'" == "check result status"
cf _all using `dta'
import excel using sv.xls, firstrow clear allstring
assert _N == 13
cf _all using `dta'
import delimited using sv.csv, clear varnames(1) stringcols(_all)
assert _N == 13
describe, varlist
assert "`r(varlist)'" == "check result status"
cf _all using `dta'
import delimited using "my score.csv", clear varnames(1) stringcols(_all)
cf _all using `dta'
use sv2, clear
cf _all using `dta'
* without replace an existing file is not overwritten
import delimited using rerun.csv, clear varnames(1) stringcols(2)
foreach f in sv.xlsx sv.csv sv.dta {
    capture driftcheck barrier using key_ref, id(id) minagree(0.5) nostop saving(`f')
    assert _rc == 602
}
* with replace it is overwritten: minagree(0.5) now passes
foreach f in sv.xlsx sv.csv sv.dta {
    driftcheck barrier using key_ref, id(id) minagree(0.5) nostop saving(`f', replace)
}
use sv, clear
assert status[2] == "pass"
import excel using sv.xlsx, firstrow clear allstring
assert status[2] == "pass"
import delimited using sv.csv, clear varnames(1) stringcols(_all)
assert status[2] == "pass"

* ==============================================================================
* Test scorecard-13: log() appends one hash-chained line per scorecard
* ==============================================================================
* verifies: the line's fields, a stopped run is logged, verifylog passes
display as text "{hline 70}"
display as text "TEST scorecard-13: log()"
capture erase sc_checks.log
import delimited using rerun.csv, clear varnames(1) stringcols(2)
driftcheck barrier using key_ref, id(id) minagree(0.5) llm("gpt-x-2026-06-01") log(sc_checks.log)
* r() survives the log
assert r(stops) == 0 & r(warnings) == 1
capture driftcheck barrier using key_ref, id(id) minagree(0.95) log(sc_checks.log)
assert _rc == 9
assert r(stops) == 1
driftcheck verifylog using sc_checks.log
assert r(N) == 2
assert r(broken) == 0
* the fields of each line
import delimited using sc_checks.log, clear delimiters(tab) varnames(nonames) stringcols(_all)
drop if substr(v1, 1, 1) == "#"
assert _N == 2
* seq time check reference llm fingerprint n statistic status detail previous hash
assert v1[1] == "1" & v1[2] == "2"
assert v3 == "scorecard barrier"
assert v4 == "key_ref.dta"
assert v5[1] == "gpt-x-2026-06-01" & v5[2] == ""
assert v8[1] == "stops=0" & v9[1] == "warn" & v10[1] == "warnings=1"
assert v8[2] == "stops=1" & v9[2] == "stop" & v10[2] == "warnings=0"
assert v11[1] == "start" & v11[2] == v12[1]
assert strlen(v12[1]) == 64 & strlen(v12[2]) == 64
* a pass line
import delimited using rerun.csv, clear varnames(1) stringcols(2)
driftcheck barrier using key_ref, id(id) minagree(0.5) log(sc_checks.log)
import delimited using sc_checks.log, clear delimiters(tab) varnames(nonames) stringcols(_all)
drop if substr(v1, 1, 1) == "#"
assert _N == 3
assert v9[3] == "pass" & v8[3] == "stops=0" & v10[3] == "warnings=0"

* ==============================================================================
* Test scorecard-14: values mode: 6 rows, tolerance boundaries, missing rows
* ==============================================================================
* verifies: rows, the tolerance rule |d| <= tol x max(1,|ref|), zero, rows lost
display as text "{hline 70}"
display as text "TEST scorecard-14: values mode and tolerance()"
clear
set obs 6
generate id = _n
generate double y = cond(_n == 1, 0, cond(_n == 2, 10, cond(_n == 3, -10, cond(_n == 4, 0, cond(_n == 5, 1e6, .)))))
driftcheck freeze using y_ref, replace
* tolerance(0.5): 0 may move by 0.5, 10 by 5, -10 by 5, 1e6 by 5e5
replace y = 0.5 in 1
replace y = 15 in 2
replace y = -15 in 3
replace y = -0.5 in 4
replace y = 1.5e6 in 5
* row 6: missing in both counts as the same
driftcheck y using y_ref, id(id) values tolerance(0.5) saving(sc.dta, replace)
assert r(stops) == 0 & r(warnings) == 0
use sc, clear
assert _N == 6
local i 0
foreach c of global valrows {
    local ++i
    assert check[`i'] == "`c'"
}
assert result[2] == "6 of 6; largest difference " + strofreal(5e5, "%10.0g") & status[2] == "pass"
assert result[3] == "not checked; add digits()" & status[3] == "-"
assert result[4] == "not checked; add digits()" & status[4] == "-"
assert result[5] == "not checked; add digits()" & status[5] == "-"
assert result[6] == "not checked; add llm(), prompt()" & status[6] == "-"
* just past the boundary: 0.625 from 0, 15.25 from 10
use y_ref, clear
replace y = 0.625 in 1
replace y = 15.25 in 2
capture driftcheck y using y_ref, id(id) values tolerance(0.5) saving(sc.dta, replace)
assert _rc == 9
assert r(stops) == 1
scrow sc.dta "Values within tolerance"
assert `"`r(result)'"' == "4 of 6; largest difference 5.25" & "`r(status)'" == "stop"
* the default tolerance 1e-6 near zero: 1e-7 is within, 3e-6 is not
use y_ref, clear
replace y = 1e-7 in 1
driftcheck y using y_ref, id(id) values saving(sc.dta, replace)
assert r(stops) == 0
replace y = 3e-6 in 1
capture driftcheck y using y_ref, id(id) values
assert _rc == 9
* missing now (reference had a value) and a dropped row count as failures;
* an added row is not compared
use y_ref, clear
replace y = . in 2
drop in 3
set obs 6
replace id = 99 in 6
replace y = 1 in 6
driftcheck y using y_ref, id(id) values nostop saving(sc.dta, replace)
assert r(stops) == 1
scrow sc.dta "Values within tolerance"
* N is the 6 reference rows: id 2 is missing now and id 3 was dropped; id 6
* is missing in both (same); id 99 is new and not compared
assert `"`r(result)'"' == "4 of 6; largest difference 0"
* digits() given but too few values for the last-digit and Benford tests
clear
set obs 6
generate id = _n
generate double y2 = _n * 1.23
driftcheck freeze using y2_ref, llm("m1") replace
driftcheck y2 using y2_ref, id(id) values digits(2) saving(sc.dta, replace)
scrow sc.dta "Final digits even?"
assert `"`r(result)'"' == "not checked; needs 30 or more values" & "`r(status)'" == "-"
scrow sc.dta "First digits fit Benford?"
assert `"`r(result)'"' == "not checked; needs 50 or more positive values spanning 100-fold"
* final digits 3 6 9 2 5 8: one of six ends in 0 or 5, then and now
scrow sc.dta "More values end in 0 or 5?"
assert `"`r(result)'"' == "p = " + strofreal(1, "%5.3f") & "`r(status)'" == "pass"
* values mode with settings: the LLM row works the same way
driftcheck y2 using y2_ref, id(id) values llm("m1") saving(sc.dta, replace)
scrow sc.dta "LLM settings"
assert `"`r(result)'"' == "same as at freeze" & "`r(status)'" == "pass"
driftcheck y2 using y2_ref, id(id) values llm("m2") saving(sc.dta, replace)
assert r(warnings) == 1 & r(stops) == 0
scrow sc.dta "LLM settings"
assert `"`r(result)'"' == "changed: llm" & "`r(status)'" == "warn"

* ==============================================================================
* Test scorecard-15: the digit checks against independent tests
* ==============================================================================
* verifies: Fisher p by hypergeometric sums, chi-squared final digits, Benford
display as text "{hline 70}"
display as text "TEST scorecard-15: digits() checks"
* reference: final digits at 2 decimals spread evenly (each digit 6 times)
clear
set obs 60
generate id = _n
generate double v = _n + mod(_n, 10) / 100
driftcheck freeze using v_ref, replace
* now: every value ends in 0 or 5 at 2 decimals, within tolerance(0.1)
generate double vref = v
replace v = _n + 0.05 * mod(_n, 2)
generate double ad = abs(v - vref)
summarize ad, meanonly
local maxd = r(max)
drop vref ad
* Fisher exact p (two-sided) from hypergeometric probabilities
* reference: 12 of 60 end in 0 or 5 (digits 0 and 5); now: 60 of 60
local hr 12
local hn 60
local nr 60
local nn 60
local Nt = `nr' + `nn'
local M = `hr' + `hn'
local pobs = hypergeometricp(`Nt', `M', `nr', `hr')
local pf 0
forvalues x = `=max(0, `M' - `nn')'/`=min(`M', `nr')' {
    local px = hypergeometricp(`Nt', `M', `nr', `x')
    if `px' <= `pobs' * (1 + 1e-7) local pf = `pf' + `px'
}
* final digits now: 30 zeros and 30 fives
local chi = 2 * (30 - 6)^2 / 6 + 8 * (0 - 6)^2 / 6
local pl = chi2tail(9, `chi')
driftcheck v using v_ref, id(id) values digits(2) tolerance(0.1) saving(sc.dta, replace)
assert r(stops) == 0
assert r(warnings) == 2
scrow sc.dta "More values end in 0 or 5?"
assert `"`r(result)'"' == "p = " + strofreal(`pf', "%5.3f") & "`r(status)'" == "warn"
scrow sc.dta "Final digits even?"
assert `"`r(result)'"' == "p = " + strofreal(`pl', "%5.3f") & "`r(status)'" == "warn"
scrow sc.dta "Values within tolerance"
assert `"`r(result)'"' == "60 of 60; largest difference " + strofreal(`maxd', "%10.0g")
* identical values: the digit checks pass and the reference rows are the same
use v_ref, clear
driftcheck v using v_ref, id(id) values digits(2) saving(sc.dta, replace)
assert r(stops) == 0 & r(warnings) == 0
scrow sc.dta "Final digits even?"
assert `"`r(result)'"' == "p = " + strofreal(1, "%5.3f") & "`r(status)'" == "pass"
* Benford: 60 values spread log-uniformly over 1 to 1000 in the reference
clear
set obs 60
generate id = _n
generate double b = 10^(3 * (_n - 0.5) / 60)
driftcheck freeze using b_ref, replace
* now: every first digit is 9 (within tolerance(10) of the reference)
replace b = 9.5 * 10^floor(log10(b))
foreach w in ref now {
    if "`w'" == "ref" {
        preserve
        use b_ref, clear
    }
    generate byte fd = floor(b / 10^floor(log10(b)))
    local chi 0
    forvalues d = 1/9 {
        count if fd == `d'
        local e = 60 * log10(1 + 1/`d')
        local chi = `chi' + (r(N) - `e')^2 / `e'
    }
    local pb_`w' = chi2tail(8, `chi')
    drop fd
    if "`w'" == "ref" restore
}
assert `pb_ref' >= 0.05 & `pb_now' < 0.05
driftcheck b using b_ref, id(id) values digits(1) tolerance(10) saving(sc.dta, replace)
scrow sc.dta "First digits fit Benford?"
assert `"`r(result)'"' == "p = " + strofreal(`pb_now', "%5.3f") & "`r(status)'" == "warn"
* alpha() passes through to the digit checks: below p, the row passes
driftcheck b using b_ref, id(id) values digits(1) tolerance(10) alpha(`=max(`pb_now' / 2, 1e-300)') saving(sc.dta, replace)
scrow sc.dta "First digits fit Benford?"
assert "`r(status)'" == "pass"

* ==============================================================================
* Test scorecard-16: multi-variable id(), string ids, rows added and dropped
* ==============================================================================
* verifies: id(str num) merge; new rows not compared; dropped rows count against
display as text "{hline 70}"
display as text "TEST scorecard-16: id() with two variables, rows added and dropped"
clear
set obs 40
generate str6 site = cond(_n <= 20, "north", "south")
generate wave = mod(_n - 1, 20) + 1
generate str10 ans = cond(mod(_n, 3) == 0, "yes", "no")
driftcheck freeze using two_ref, replace
* drop 2 rows, add 3 new ones, change 1 answer
drop if site == "south" & inlist(wave, 1, 2)
set obs 41
replace site = "east" in 39/41
replace wave = _n in 39/41
replace ans = "yes" in 39/41
replace ans = cond(ans == "yes", "no", "yes") if site == "north" & wave == 5
* agreement over the 40 reference rows: 40 - 2 dropped - 1 changed = 37
cii proportions 40 37, wilson
local exp = "37 of 40 same (92.5%; CI " + strofreal(100*r(lb), "%5.1f") + " to " + strofreal(100*r(ub), "%5.1f") + "%); minimum 0.900"
driftcheck ans using two_ref, id(site wave) minagree(0.9) saving(sc.dta, replace)
assert r(stops) == 0
scrow sc.dta "Agreement"
assert `"`r(result)'"' == `"`exp'"' & "`r(status)'" == "pass"
* one id alone does not identify the rows
capture driftcheck ans using two_ref, id(wave) minagree(0.9)
assert _rc == 459
* a string id alone
clear
set obs 10
generate str3 sid = "a" + string(_n)
generate double z = _n * 1.5
driftcheck freeze using sid_ref, replace
replace z = z + 1 in 4
capture driftcheck z using sid_ref, id(sid) values saving(sc.dta, replace)
assert _rc == 9
scrow sc.dta "Values within tolerance"
assert `"`r(result)'"' == "9 of 10; largest difference 1"

* ==============================================================================
* Test scorecard-17: a single category; varabbrev-sensitive names; values on strings
* ==============================================================================
* verifies: kappa/AC1 shown as missing; x is not xx; values ignored for strings
display as text "{hline 70}"
display as text "TEST scorecard-17: one category, prefix names, values on a string"
clear
set obs 12
generate id = _n
generate str4 one = "same"
driftcheck freeze using one_ref, replace
driftcheck one using one_ref, id(id) minagree(1) saving(sc.dta, replace)
assert r(stops) == 0
scrow sc.dta "Agreement"
assert substr(`"`r(result)'"', 1, 23) == "12 of 12 same (100.0%; "
scrow sc.dta "Kappa and AC1"
* with one category neither kappa nor AC1 is defined
assert `"`r(result)'"' == "kappa ., AC1 ."
scrow sc.dta "Change rate, upper bound"
assert `"`r(result)'"' == strofreal(100*(1 - 0.05^(1/12)), "%5.1f") + "% (one-sided exact bound)"
* prefix names: x and xx both exist; the scorecard checks x, not xx
clear
set obs 8
generate id = _n
generate double x = _n
generate double xx = 100 * _n
driftcheck freeze using px_ref, replace
replace xx = xx + 50
driftcheck x using px_ref, id(id) values saving(sc.dta, replace)
assert r(stops) == 0
capture driftcheck xx using px_ref, id(id) values
assert _rc == 9
* a reference holding only xx: x cannot be found there
keep id xx
driftcheck freeze using pxx_ref, replace
generate double x = 1
capture driftcheck x using pxx_ref, id(id) values
assert _rc == 111
* values on a string variable: labels mode, which needs minagree()
import delimited using rerun.csv, clear varnames(1) stringcols(2)
capture driftcheck barrier using key_ref, id(id) values
assert _rc == 198
driftcheck barrier using key_ref, id(id) values minagree(0.5) saving(sc.dta, replace)
scstatus sc.dta
assert r(N) == 13
* a variable named like a subcommand needs the scorecard keyword
use num_now, clear
rename bcode code
driftcheck freeze using code_ref, replace
driftcheck scorecard code using code_ref, id(id) minagree(1) saving(sc.dta, replace)
scstatus sc.dta
assert r(N) == 13
* numeric codes with value labels in values mode compare the numbers
use num_now, clear
driftcheck bcode using num_ref, id(id) values nostop saving(sc.dta, replace)
scstatus sc.dta
assert r(N) == 6
scrow sc.dta "Values within tolerance"
* 16 equal, 3 changed, 1 missing now
assert substr(`"`r(result)'"', 1, 8) == "16 of 20"

* ==============================================================================
* Test scorecard-18: long results wrap in the log without truncation
* ==============================================================================
* verifies: no table line over 80 columns; the pieces rebuild the saved result
display as text "{hline 70}"
display as text "TEST scorecard-18: wrapping"
import delimited using rerun.csv, clear varnames(1) stringcols(2)
log using wrap.log, text replace name(wrap)
driftcheck barrier using key_ref, id(id) minagree(0.95) nostop llm("a") fingerprint("b") ///
    temperature("1") seed("9") prompt("other") saving(wrap.dta, replace)
log close wrap
readtable wrap.log
generate w = strlen(line)
summarize w, meanonly
assert r(max) <= 80
* rebuild each result from its pieces
generate str200 l = substr(line, 1, 200)
split l, parse("|") generate(c)
drop if trim(c1) == "Check"
generate long ord = _n
replace c1 = trim(c1)
generate long g = sum(c1 != "")
generate strL piece = trim(c2)
generate str8 st = trim(c3)
sort g ord
by g: replace piece = piece[_n - 1] + " " + piece if _n > 1
by g: replace st = st[1]
by g: replace c1 = c1[1]
by g: keep if _n == _N
assert _N == 13
keep c1 piece st
* the agreement and settings rows needed more than one line
merge 1:1 _n using wrap.dta, nogenerate
assert c1 == check
assert itrim(piece) == itrim(result)
assert st == status
* the longest results did wrap
assert strlen(result[2]) > 37 & strlen(result[13]) > 37

* ==============================================================================
* Test scorecard-19: a 38-character piece keeps the columns aligned
* ==============================================================================
* verifies: the | separators stay at columns 31 and 71 on every table line
display as text "{hline 70}"
display as text "TEST scorecard-19: column alignment"
clear
set obs 10
generate id = _n
generate double q = 0
driftcheck freeze using q_ref, replace
replace q = 1.2345678
log using align.log, text replace name(align)
driftcheck q using q_ref, id(id) values tolerance(2) saving(align.dta, replace)
log close align
use align, clear
assert result[2] == "10 of 10; largest difference 1.2345678"
readtable align.log
generate p1 = strpos(line, "|")
generate p2 = p1 + strpos(substr(line, p1 + 1, .), "|")
assert p1 == 31
* BUG: wrapped piece can be 38 characters wide, which pushes the second | to column 72
assert p2 == 71

* ==============================================================================
* Test scorecard-20: nostop does not excuse an edited or unsigned reference
* ==============================================================================
* verifies: the help says "An edited reference still stops the run" under nostop
display as text "{hline 70}"
display as text "TEST scorecard-20: nostop and an edited reference"
import delimited using rerun.csv, clear varnames(1) stringcols(2)
* driftcheck labels stops here even with nostop
capture driftcheck labels barrier using edited_ref, id(id) minagree(0.5) nostop
assert _rc == 9
capture driftcheck labels barrier using unsigned_ref, id(id) minagree(0.5) nostop
assert _rc == 9
* BUG: scorecard with nostop does not stop on an edited reference
capture driftcheck barrier using edited_ref, id(id) minagree(0.5) nostop
assert _rc == 9
* BUG: scorecard with nostop does not stop on an unsigned reference
capture driftcheck barrier using unsigned_ref, id(id) minagree(0.5) nostop
assert _rc == 9

* ==============================================================================
* Test scorecard-21: the scorecard digit checks follow the values rule
* ==============================================================================
* verifies: no warning when the reference had the same digit pattern, or when
* fewer values now end in 0 or 5 (driftcheck values does not warn on either)
display as text "{hline 70}"
display as text "TEST scorecard-21: digit checks agree with driftcheck values"
* every value ends in 5 at 2 decimals, in the reference and now
clear
set obs 60
generate id = _n
generate double u = _n + 0.05
driftcheck freeze using u_ref, replace
replace u = _n + 0.03
driftcheck values u using u_ref, id(id) digits(2) tolerance(0.1)
assert r(warnings) == 0
assert r(p_lastdigit) < 0.05
assert r(p_heap) < 0.05
driftcheck u using u_ref, id(id) values digits(2) tolerance(0.1) saving(sc.dta, replace)
* BUG: scorecard digit checks warn when driftcheck values does not
assert r(warnings) == 0
scrow sc.dta "Final digits even?"
* BUG: the final-digit row warns though the reference digits were just as uneven
assert "`r(status)'" == "pass"
scrow sc.dta "More values end in 0 or 5?"
* BUG: the 0-or-5 row warns though fewer values now end in 0 or 5
assert "`r(status)'" == "pass"

* ==============================================================================
* Test scorecard-22: settings given now but not stored at freeze
* ==============================================================================
* verifies: the row does not claim "same as at freeze" when nothing was stored
display as text "{hline 70}"
display as text "TEST scorecard-22: settings not stored at freeze"
import delimited using rerun.csv, clear varnames(1) stringcols(2)
driftcheck barrier using plain_ref, id(id) minagree(0.5) llm("gpt-x-2026-06-01") saving(sc.dta, replace)
scrow sc.dta "LLM settings"
* BUG: the row says "same as at freeze" though plain_ref stores no settings
assert `"`r(result)'"' != "same as at freeze"

* ==============================================================================
* Test scorecard-23: margin() given and margins unchanged
* ==============================================================================
* verifies: the margin row passes rather than saying the option is missing
display as text "{hline 70}"
display as text "TEST scorecard-23: unchanged margins"
use sil_now, clear
replace margin = 0.9
driftcheck barrier using sil_ref, id(id) minagree(0.5) margin(margin) saving(sc.dta, replace)
scrow sc.dta "Less sure of same answers?"
* BUG: identical margins give "not checked; add margin()" though margin() was given
assert "`r(status)'" == "pass"

* ==============================================================================
* Test scorecard-24: the pass row of the reference, the title line, and r()
* ==============================================================================
* verifies: "unchanged since <frozen time>", the title in each mode, r() holds
* only r(stops) and r(warnings), and the saved-file message
display as text "{hline 70}"
display as text "TEST scorecard-24: reference row, title line, r()"
use key_ref, clear
local fr : char _dta[driftcheck_frozen]
assert "`fr'" != ""
import delimited using rerun.csv, clear varnames(1) stringcols(2)
log using title.log, text replace name(title)
driftcheck barrier using key_ref, id(id) minagree(0.5) saving(sc.dta, replace)
local sc : r(scalars)
local mc : r(macros)
local sc : list sort sc
assert r(N) == .
log close title
assert "`sc'" == "stops warnings"
assert `"`mc'"' == ""
scrow sc.dta "Reference file"
assert `"`r(result)'"' == "unchanged since `fr'" & "`r(status)'" == "pass"
assert r(row) == 1
mata: _m = cat("title.log")
mata: st_numscalar("_t", sum(_m :== "driftcheck scorecard: barrier against key_ref.dta (labels)"))
mata: st_numscalar("_s", sum(_m :== "Scorecard saved to sc.dta"))
mata: st_numscalar("_h", sum(strtrim(_m) :== "Check                        | Result                                | Status"))
mata: mata drop _m
assert scalar(_t) == 1
assert scalar(_s) == 1
assert scalar(_h) == 1
* values mode: the title says values, and r() again holds only the two
clear
set obs 5
generate id = _n
generate double x = _n
log using title2.log, text replace name(title2)
driftcheck x using tiny_ref, id(id) values
local sc : r(scalars)
local sc : list sort sc
* (log close clears r(), so check r() first)
assert r(stops) == 0 & r(warnings) == 0
log close title2
assert "`sc'" == "stops warnings"
mata: _m = cat("title2.log")
mata: st_numscalar("_t", sum(_m :== "driftcheck scorecard: x against tiny_ref.dta (values)"))
mata: st_numscalar("_s", sum(strpos(_m, "Scorecard saved to") :> 0))
mata: mata drop _m
assert scalar(_t) == 1
* no saving(): no saved-file message
assert scalar(_s) == 0

* ==============================================================================
* Test scorecard-25: the text of each "not checked" row
* ==============================================================================
* verifies: each row that needs an option says which, with status -
display as text "{hline 70}"
display as text "TEST scorecard-25: not-checked rows"
import delimited using rerun.csv, clear varnames(1) stringcols(2)
driftcheck barrier using key_ref, id(id) minagree(0.5) saving(sc.dta, replace)
use sc, clear
assert result[3] == "not checked; freeze with answer() and replicates()" & status[3] == "-"
assert result[4] == "not checked; needs replicates()" & status[4] == "-"
assert result[8] == "not checked; add gold()" & status[8] == "-"
assert result[9] == "not checked; add holdout()" & status[9] == "-"
assert result[10] == "not checked; add canary()" & status[10] == "-"
assert result[11] == "not checked; add margin()" & status[11] == "-"
assert result[12] == "not checked; add prob() and gold()" & status[12] == "-"
* the rerun's changes: Stuart-Maxwell computed, kappa row info
assert status[5] == "info" & status[7] == "info"
* gold() alone: the Brier row still needs prob()
use sil_now, clear
driftcheck barrier using sil_ref, id(id) minagree(0.5) gold(gold) saving(sc.dta, replace)
scrow sc.dta "Calibration (Brier)"
assert `"`r(result)'"' == "not checked; add prob() and gold()" & "`r(status)'" == "-"
scrow sc.dta "Accuracy on gold answers"
assert substr(`"`r(result)'"', 1, 4) == "now "

* ==============================================================================
* Test scorecard-26: replicate runs that all match the answers (band mean 1)
* ==============================================================================
* verifies: any change stops (p = 0); identical answers pass both rows
display as text "{hline 70}"
display as text "TEST scorecard-26: replicate mean of 1"
import delimited using key.csv, clear varnames(1)
keep id barrier
generate r1 = barrier
generate r2 = barrier
driftcheck freeze using band1_ref, answer(barrier) replicates(r1 r2) replace
assert r(band_p) == 1
driftcheck barrier using band1_ref, id(id) saving(sc.dta, replace)
assert r(stops) == 0 & r(warnings) == 0
scrow sc.dta "Below replicate runs?"
* P(X <= 20 | p = 1) = 1 - P(X >= 21) = 1
assert `"`r(result)'"' == "p = 1.0000 against 2 runs, mean 1.000" & "`r(status)'" == "pass"
scrow sc.dta "Too stable (cache)?"
assert `"`r(result)'"' == "p = 1.0000" & "`r(status)'" == "pass"
import delimited using rerun.csv, clear varnames(1) stringcols(2)
capture driftcheck barrier using band1_ref, id(id) saving(sc.dta, replace)
assert _rc == 9
assert r(stops) == 1 & r(warnings) == 0
scrow sc.dta "Below replicate runs?"
assert `"`r(result)'"' == "p = " + strofreal(binomial(20, 16, 1), "%6.4f") + " against 2 runs, mean 1.000"
assert `"`r(result)'"' == "p = 0.0000 against 2 runs, mean 1.000" & "`r(status)'" == "stop"
scrow sc.dta "Too stable (cache)?"
assert "`r(status)'" == "pass"

* ==============================================================================
* Test scorecard-27: a change with too few rows to test its direction
* ==============================================================================
* verifies: "too few categories to test", kappa and AC1 missing, 0 of 3 same
display as text "{hline 70}"
display as text "TEST scorecard-27: one row answered both times"
clear
input id str4 ans
1 "a"
2 "b"
3 "c"
end
driftcheck freeze using few_ref, replace
replace ans = "b" in 1
replace ans = "" in 2/3
driftcheck ans using few_ref, id(id) minagree(0) saving(sc.dta, replace)
assert r(stops) == 0 & r(warnings) == 0
scrow sc.dta "Changes lean one way?"
assert `"`r(result)'"' == "too few categories to test" & "`r(status)'" == "pass"
scrow sc.dta "Kappa and AC1"
assert `"`r(result)'"' == "kappa ., AC1 ."
cii proportions 3 0, wilson
local exp = "0 of 3 same (0.0%; CI " + strofreal(100*r(lb), "%5.1f") + " to " + strofreal(100*r(ub), "%5.1f") + "%); minimum 0.000"
scrow sc.dta "Agreement"
assert `"`r(result)'"' == `"`exp'"' & "`r(status)'" == "pass"
* the same data with minagree(0.0001) stop
capture driftcheck ans using few_ref, id(id) minagree(0.0001)
assert _rc == 9

* ==============================================================================
* Test scorecard-28: gap() and the Brier rule at their boundaries; a canary row
* left blank
* ==============================================================================
* verifies: a drop equal to gap() passes, a larger one warns; Brier now equal
* to the reference plus 0.05 passes; a blank canary answer counts as failed
display as text "{hline 70}"
display as text "TEST scorecard-28: boundaries of gap() and Brier"
clear
set obs 20
generate id = _n
generate str1 ans = cond(mod(_n, 2), "a", "b")
generate str1 gold = ans
generate double prob = 1
generate byte canary = id == 1
generate byte holdout = id > 16
driftcheck freeze using gb_ref, replace
* gold: 5 rows now wrong, so accuracy falls from 1 to 0.75 (exactly 0.25)
replace ans = "a" if inlist(id, 2, 4, 6, 8, 10)
count if ans == gold
assert r(N) == 15
driftcheck ans using gb_ref, id(id) minagree(0) gold(gold) gap(0.25) saving(sc.dta, replace)
scrow sc.dta "Accuracy on gold answers"
assert `"`r(result)'"' == "now 0.750, reference 1.000" & "`r(status)'" == "pass"
driftcheck ans using gb_ref, id(id) minagree(0) gold(gold) gap(0.2499) saving(sc.dta, replace)
scrow sc.dta "Accuracy on gold answers"
assert "`r(status)'" == "warn"
* Brier: one wrong answer at probability 1 gives (1 - 0)^2 / 20 = 0.05
replace ans = gold
replace ans = "a" if id == 2
driftcheck ans using gb_ref, id(id) minagree(0) gold(gold) prob(prob) saving(sc.dta, replace)
assert r(warnings) == 0
scrow sc.dta "Calibration (Brier)"
assert `"`r(result)'"' == "now 0.0500, reference 0.0000" & "`r(status)'" == "pass"
replace ans = "a" if id == 4
driftcheck ans using gb_ref, id(id) minagree(0) gold(gold) prob(prob) saving(sc.dta, replace)
assert r(warnings) == 1
scrow sc.dta "Calibration (Brier)"
assert `"`r(result)'"' == "now 0.1000, reference 0.0000" & "`r(status)'" == "warn"
* holdout: 3 of 4 holdout rows the same, 16 of 16 others: a gap of 0.25
replace ans = gold
replace ans = "a" if id == 18
driftcheck ans using gb_ref, id(id) minagree(0) holdout(holdout) gap(0.25) saving(sc.dta, replace)
scrow sc.dta "Sealed holdout"
assert `"`r(result)'"' == "holdout 0.750, other rows 1.000" & "`r(status)'" == "pass"
driftcheck ans using gb_ref, id(id) minagree(0) holdout(holdout) gap(0.2499) saving(sc.dta, replace)
assert r(warnings) == 1
scrow sc.dta "Sealed holdout"
assert "`r(status)'" == "warn"
* a blank answer on the canary row counts as a failed canary
replace ans = gold
replace ans = "" if id == 1
driftcheck ans using gb_ref, id(id) minagree(0) canary(canary) saving(sc.dta, replace)
assert r(warnings) == 1
scrow sc.dta "Canary rows"
assert `"`r(result)'"' == "1 failed" & "`r(status)'" == "warn"
* gold(), holdout(), canary() name variables of the reference only: dropping
* them from memory changes nothing
drop gold canary holdout
driftcheck ans using gb_ref, id(id) minagree(0) canary(canary) saving(sc.dta, replace)
scrow sc.dta "Canary rows"
assert `"`r(result)'"' == "1 failed"
* a gold() variable missing from the reference is an error
capture driftcheck ans using gb_ref, id(id) minagree(0) gold(nogold)
assert _rc == 111

* ==============================================================================
* Test scorecard-29: values mode with tolerance(0), digits(0), a string
* reference, and no values now
* ==============================================================================
* verifies: exact equality; digits(0) passes through and matches driftcheck
* values; Fisher p by hypergeometric sums; error 109
display as text "{hline 70}"
display as text "TEST scorecard-29: tolerance(0), digits(0), strings, no values"
clear
set obs 5
generate id = _n
generate double t = _n * 1.1
driftcheck freeze using t_ref, replace
driftcheck t using t_ref, id(id) values tolerance(0) saving(sc.dta, replace)
assert r(stops) == 0
scrow sc.dta "Values within tolerance"
assert `"`r(result)'"' == "5 of 5; largest difference 0"
replace t = t + 1e-12 in 1
capture driftcheck t using t_ref, id(id) values tolerance(0) saving(sc.dta, replace)
assert _rc == 9
scrow sc.dta "Values within tolerance"
assert substr(`"`r(result)'"', 1, 28) == "4 of 5; largest difference 1"
* digits(0): reference 1 to 60 (12 end in 0 or 5); now rounded up to a multiple of 5
clear
set obs 60
generate id = _n
generate double w = _n
driftcheck freeze using w_ref, replace
replace w = 5 * ceil(_n / 5)
local Nt 120
local M = 12 + 60
local pobs = hypergeometricp(`Nt', `M', 60, 12)
local pf 0
forvalues x = `=max(0, `M' - 60)'/`=min(`M', 60)' {
    local px = hypergeometricp(`Nt', `M', 60, `x')
    if `px' <= `pobs' * (1 + 1e-7) local pf = `pf' + `px'
}
* final digits now: 30 fives and 30 zeros
local pl = chi2tail(9, 2 * (30 - 6)^2 / 6 + 8 * 6)
driftcheck values w using w_ref, id(id) digits(0) tolerance(5)
local vw = r(warnings)
assert reldif(r(p_heap), `pf') < 1e-6
driftcheck w using w_ref, id(id) values digits(0) tolerance(5) saving(sc.dta, replace)
assert r(warnings) == `vw' & r(warnings) == 2
assert r(stops) == 0
scrow sc.dta "More values end in 0 or 5?"
assert `"`r(result)'"' == "p = " + strofreal(`pf', "%5.3f") & "`r(status)'" == "warn"
scrow sc.dta "Final digits even?"
assert `"`r(result)'"' == "p = " + strofreal(`pl', "%5.3f") & "`r(status)'" == "warn"
scrow sc.dta "First digits fit Benford?"
* 60 positive values, but 1 to 60 spans less than 100-fold
assert `"`r(result)'"' == "not checked; needs 50 or more positive values spanning 100-fold"
* a string in the reference cannot be compared as values
clear
set obs 5
generate id = _n
generate str3 sx = string(_n)
driftcheck freeze using sx_ref, replace
drop sx
generate double sx = _n
capture driftcheck sx using sx_ref, id(id) values
assert _rc == 109
* no values now: every row fails, and the digit rows say why they did not run
use t_ref, clear
replace t = .
capture driftcheck t using t_ref, id(id) values digits(1) saving(sc.dta, replace)
assert _rc == 9
scrow sc.dta "Values within tolerance"
assert `"`r(result)'"' == "0 of 5; largest difference ." & "`r(status)'" == "stop"
scrow sc.dta "Final digits even?"
assert `"`r(result)'"' == "not checked; needs 30 or more values"
scrow sc.dta "More values end in 0 or 5?"
assert "`r(status)'" == "-"
* BUG: the 0-or-5 row gives the Benford reason when there are no values to test
assert strpos(`"`r(result)'"', "100-fold") == 0

* ==============================================================================
* Test scorecard-30: saving() passes export options through
* ==============================================================================
* verifies: sheet() for Excel, delimiter() for CSV, a file in a subfolder
display as text "{hline 70}"
display as text "TEST scorecard-30: export options in saving()"
capture mkdir sub
import delimited using rerun.csv, clear varnames(1) stringcols(2)
driftcheck barrier using key_ref, id(id) minagree(0.5) saving(sv3.xlsx, sheet("Scores") replace)
driftcheck barrier using key_ref, id(id) minagree(0.5) saving(sv3.csv, delimiter(";") replace)
driftcheck barrier using key_ref, id(id) minagree(0.5) saving(sub/sv3.dta, replace)
use sub/sv3, clear
assert _N == 13
tempfile d3
save `d3'
import excel using sv3.xlsx, sheet("Scores") firstrow clear allstring
assert _N == 13
cf _all using `d3'
import delimited using sv3.csv, clear varnames(1) delimiters(";") stringcols(_all)
assert _N == 13
cf _all using `d3'
* the file really uses semicolons
mata: _m = cat("sv3.csv")
mata: st_numscalar("_h", _m[1] == "check;result;status")
mata: mata drop _m
assert scalar(_h) == 1

* ==============================================================================
* Test scorecard-31: log() fields in values mode and for an edited reference
* ==============================================================================
* verifies: check name, fingerprint, n, status; a stopped run on an edited
* reference is logged; nostop still logs the stop status
display as text "{hline 70}"
display as text "TEST scorecard-31: log() details"
capture erase sc2_checks.log
clear
set obs 5
generate id = _n
generate double x = _n
driftcheck x using tiny_ref, id(id) values fingerprint("fp_z") llm("m9") log(sc2_checks.log)
import delimited using rerun.csv, clear varnames(1) stringcols(2)
capture driftcheck barrier using edited_ref, id(id) minagree(0.5) log(sc2_checks.log)
assert _rc == 9
driftcheck barrier using key_ref, id(id) minagree(0.95) nostop log(sc2_checks.log)
driftcheck verifylog using sc2_checks.log
assert r(N) == 3 & r(broken) == 0
import delimited using sc2_checks.log, clear delimiters(tab) varnames(nonames) stringcols(_all)
drop if substr(v1, 1, 1) == "#"
assert _N == 3
assert v3[1] == "scorecard x" & v4[1] == "tiny_ref.dta" & v5[1] == "m9" & v6[1] == "fp_z"
assert v7 == "."
assert v8[1] == "stops=0" & v9[1] == "pass" & v10[1] == "warnings=0"
assert v3[2] == "scorecard barrier" & v4[2] == "edited_ref.dta"
assert v8[2] == "stops=1" & v9[2] == "stop"
assert v8[3] == "stops=1" & v9[3] == "stop"

* ==============================================================================
* Test scorecard-32: errors from the merge and from margin()
* ==============================================================================
* verifies: id missing in the reference 111, reference not unique 459, no
* matching rows (labels and values modes both stop with r(2000), as
* driftcheck labels and driftcheck values do), numeric id
* against string id 106, margin() 109
display as text "{hline 70}"
display as text "TEST scorecard-32: merge and margin errors"
import delimited using rerun.csv, clear varnames(1) stringcols(2)
generate id2 = id
capture driftcheck barrier using key_ref, id(id2) minagree(0.5)
assert _rc == 111
* a reference that is not unique on id()
use key_ref, clear
replace id = 1 in 2
driftcheck freeze using dup_ref, replace
import delimited using rerun.csv, clear varnames(1) stringcols(2)
capture driftcheck barrier using dup_ref, id(id) minagree(0.5)
assert _rc == 459
* no row of the reference in memory: labels mode stops with r(2000), the
* code driftcheck labels and the help give when no rows match
replace id = id + 1000
capture driftcheck barrier using key_ref, id(id) minagree(0.5) saving(sc.dta, replace)
assert _rc == 2000
clear
set obs 5
generate id = _n + 1000
generate double x = _n
capture driftcheck x using tiny_ref, id(id) values saving(sc.dta, replace)
assert _rc == 2000
* a string id in memory against a numeric one in the reference
import delimited using rerun.csv, clear varnames(1) stringcols(2)
tostring id, replace
capture driftcheck barrier using key_ref, id(id) minagree(0.5)
assert _rc == 106
* margin() numeric in the reference, string or absent in memory
use sil_now, clear
drop margin
capture driftcheck barrier using sil_ref, id(id) minagree(0.5) margin(margin)
assert _rc == 109
generate margin = "0.9"
capture driftcheck barrier using sil_ref, id(id) minagree(0.5) margin(margin)
assert _rc == 109
* two variables, or none, before using
use sil_now, clear
capture driftcheck scorecard barrier margin using sil_ref, id(id) minagree(0.5)
assert _rc == 103
capture driftcheck scorecard using sil_ref, id(id) minagree(0.5)
assert _rc == 100

* ==============================================================================
* Test scorecard-33: blank and missing answers
* ==============================================================================
* verifies: blank now against an answer counts against agreement; blank in
* both counts as the same; numeric missing in both is the same
display as text "{hline 70}"
display as text "TEST scorecard-33: blanks and missing codes"
clear
input id str3 s double c
1 "a" 1
2 "b" 2
3 "" .
4 "c" 3
5 "d" 4
end
driftcheck freeze using blank_ref, replace
replace s = "  " in 2
replace s = "e" in 5
replace c = . in 2
replace c = 9 in 4
* same by hand: string rows 1, 3, 4 -> 3 of 5; numeric rows 1, 3, 5 -> 3 of 5
cii proportions 5 3, wilson
local exp = "3 of 5 same (60.0%; CI " + strofreal(100*r(lb), "%5.1f") + " to " + strofreal(100*r(ub), "%5.1f") + "%); minimum 0.500"
driftcheck s using blank_ref, id(id) minagree(0.5) saving(sc.dta, replace)
scrow sc.dta "Agreement"
assert `"`r(result)'"' == `"`exp'"' & "`r(status)'" == "pass"
driftcheck c using blank_ref, id(id) minagree(0.5) saving(sc.dta, replace)
scrow sc.dta "Agreement"
assert `"`r(result)'"' == `"`exp'"' & "`r(status)'" == "pass"
* values mode on c: id 2 missing now, id 4 outside, id 3 missing in both
capture driftcheck c using blank_ref, id(id) values saving(sc.dta, replace)
assert _rc == 9
scrow sc.dta "Values within tolerance"
assert `"`r(result)'"' == "3 of 5; largest difference 6"

* ==============================================================================
* Test scorecard-34: alpha() reaches the margin test; the table stays aligned
* ==============================================================================
* verifies: alpha below the signed-rank p turns the margin row to pass; the
* first | is at column 31 on every line of the wrapped table
display as text "{hline 70}"
display as text "TEST scorecard-34: alpha() and the margin test; alignment"
use sil_now, clear
rename (barrier margin) (now mnow)
merge 1:1 id using sil_ref, nogenerate keepusing(barrier margin)
signrank mnow = margin if now == barrier
local pm2 = normal(r(z))
assert `pm2' > 0 & `pm2' < 0.05
use sil_now, clear
driftcheck barrier using sil_ref, id(id) minagree(0.5) margin(margin) alpha(`=`pm2' * 0.9') saving(sc.dta, replace)
scrow sc.dta "Less sure of same answers?"
assert `"`r(result)'"' == "signed-rank p = " + strofreal(`pm2', "%5.3f") & "`r(status)'" == "pass"
driftcheck barrier using sil_ref, id(id) minagree(0.5) margin(margin) alpha(`=`pm2' * 1.1') saving(sc.dta, replace)
scrow sc.dta "Less sure of same answers?"
assert "`r(status)'" == "warn"
readtable wrap.log
generate p1 = strpos(line, "|")
assert p1 == 31
generate p2 = p1 + strpos(substr(line, p1 + 1, .), "|")
assert p2 == 71
* the values-mode table also fits in 80 columns
readtable title2.log
generate w = strlen(line)
summarize w, meanonly
assert r(max) <= 80 & r(N) == 7

* ==============================================================================
* Test scorecard-35: a holdout() given but with no holdout rows
* ==============================================================================
* verifies: the row does not tell the user to add an option already given
display as text "{hline 70}"
display as text "TEST scorecard-35: holdout() with no holdout rows"
use key_ref, clear
generate byte holdout = 0
driftcheck freeze using h0_ref, replace
import delimited using rerun.csv, clear varnames(1) stringcols(2)
driftcheck barrier using h0_ref, id(id) minagree(0.5) holdout(holdout) saving(sc.dta, replace)
scrow sc.dta "Sealed holdout"
assert "`r(status)'" == "-"
* BUG: a check that could not run asks for an option that was given
assert strpos(`"`r(result)'"', "add holdout()") == 0

* --- clean up ----------------------------------------------------------------
cd "`c(tmpdir)'"
if c(os) == "Windows" {
    local w = subinstr("$dcw", "/", "\", .)
    shell rmdir /s /q "`w'"
}
else shell rm -rf "$dcw"

display as result "BATTERY scorecard PASSED"
