* ==============================================================================
* test_driftcheck.do -- test battery for the driftcheck package
* Run from any scratch directory:
*   stata-mp -b do test_driftcheck.do "<package folder>"
* Judge by the log: it ends with "ALL DRIFTCHECK TESTS PASSED", and it has no
* failed assertion.
* ==============================================================================

* --- paths: set once here; nothing below is hard-coded -----------------------
* pkgroot: argument 1 if given, else an existing $pkgroot, else the current
* folder when it holds driftcheck.ado (a repo clone), else the folder of the
* driftcheck.ado that findfile locates on the adopath.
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
set more off
set varabbrev off
adopath ++ "$pkgroot"
which driftcheck

* a scratch folder for the files the tests write
tempfile tf
global dcw "`tf'_tests"
mkdir "$dcw"
cd "$dcw"

* ==============================================================================
* Test 1: freeze saves the data, signs it, and leaves memory alone
* ==============================================================================
display as text "{hline 70}"
display as text "TEST 1: freeze"
import delimited using "$pkgroot/driftcheck_canary.csv", clear varnames(1)
assert _N == 20
datasignature
local before "`r(datasignature)'"
local fname "`c(filename)'"
driftcheck freeze using canary_ref, note("barrier codes, checked by hand")
assert "`r(file)'" == "canary_ref.dta"
assert "`r(note)'" == "barrier codes, checked by hand"
assert "`r(frozen)'" != ""
assert "`r(datasignature)'" != ""
confirm file canary_ref.dta
* memory is unchanged: same data, no new characteristics
datasignature
assert "`r(datasignature)'" == "`before'"
local c : char _dta[driftcheck_frozen]
assert "`c'" == ""
* a frozen file is replaced only with replace
rcof `"driftcheck freeze using canary_ref"' == 602
driftcheck freeze using canary_ref.dta, note("barrier codes, checked by hand") replace
* nothing to freeze
preserve
drop _all
rcof `"driftcheck freeze using empty_ref"' == 2000
restore
* the saved file carries its provenance
preserve
use canary_ref, clear
local c : char _dta[driftcheck_note]
assert "`c'" == "barrier codes, checked by hand"
local c : char _dta[driftcheck_stata]
assert substr("`c'", 1, 6) == "Stata "
datasignature confirm
restore

* ==============================================================================
* Test 2: describe reports provenance and catches an edited reference
* ==============================================================================
display as text "{hline 70}"
display as text "TEST 2: describe"
driftcheck describe using canary_ref
assert r(N) == 20
assert r(signed) == 1
assert r(changed) == 0
assert "`r(note)'" == "barrier codes, checked by hand"
* edit the reference by hand, without freezing it again
preserve
use canary_ref, clear
replace barrier = "schedule" in 1
save edited_ref, replace
restore
driftcheck describe using edited_ref
assert r(changed) == 1
* a plain dataset that driftcheck did not freeze
preserve
keep id barrier
save plain_ref, replace
restore
driftcheck describe using plain_ref
assert r(signed) == 0
assert r(changed) == 0
rcof `"driftcheck describe using no_such_file"' == 601

* ==============================================================================
* Test 3: labels, identical answers
* ==============================================================================
display as text "{hline 70}"
display as text "TEST 3: labels, no drift"
driftcheck labels barrier using canary_ref, id(id)
assert r(N) == 20
assert r(same) == 20
assert r(changed) == 0
assert r(missing) == 0
assert r(agree) == 1
assert reldif(r(kappa), 1) < 1e-12
* the data in memory are unchanged
datasignature
assert "`r(datasignature)'" == "`before'"

* ==============================================================================
* Test 4: labels after a rerun that drifted
* ==============================================================================
display as text "{hline 70}"
display as text "TEST 4: labels, drift"
import delimited using "$pkgroot/driftcheck_rerun.csv", clear varnames(1) stringcols(2)
datasignature
local rerun "`r(datasignature)'"
* default minagree(1): any change stops the run
rcof `"driftcheck labels barrier using canary_ref, id(id)"' == 9
driftcheck labels barrier using canary_ref, id(id) minagree(0.75)
assert r(N) == 20
assert r(same) == 16
assert r(changed) == 3
assert r(missing) == 1
assert r(new) == 0
assert reldif(r(agree), 0.80) < 1e-12
assert r(minagree) == 0.75
local k = r(kappa)
rcof `"driftcheck labels barrier using canary_ref, id(id) minagree(0.95)"' == 9
driftcheck labels barrier using canary_ref, id(id) minagree(0.95) nostop list(2)
assert r(changed) == 3
* the kappa matches official kap on the 19 rows answered both times
preserve
rename barrier now
merge 1:1 id using canary_ref, keepusing(barrier) nogenerate
drop if now == ""
encode barrier, generate(b1) label(bl)
encode now, generate(b2) label(bl)
kap b1 b2
assert reldif(r(kappa), `k') < 1e-12
restore
* saving() keeps one row per id with a status
driftcheck labels barrier using canary_ref, id(id) minagree(0.5) saving(lab4, replace)
preserve
use lab4, clear
assert _N == 20
confirm variable id barrier barrier_ref status
assert status == "changed" if inlist(id, 11, 15, 20)
assert status == "missing" if id == 16
assert status == "same" if !inlist(id, 11, 15, 16, 20)
assert barrier_ref == "transport" & barrier == "other" if id == 11
restore
datasignature
assert "`r(datasignature)'" == "`rerun'"

* ==============================================================================
* Test 5: labels, rows added or dropped since the freeze
* ==============================================================================
display as text "{hline 70}"
display as text "TEST 5: labels, new and dropped rows"
preserve
drop if id == 3
set obs `=_N + 1'
replace id = 21 in l
replace barrier = "none" in l
driftcheck labels barrier using canary_ref, id(id) nostop
assert r(N) == 20
assert r(new) == 1
assert r(missing) == 2
assert r(same) == 15
restore

* ==============================================================================
* Test 6: labels on numeric codes with a value label
* ==============================================================================
display as text "{hline 70}"
display as text "TEST 6: labels, numeric codes"
preserve
use canary_ref, clear
encode barrier, generate(code)
keep id code
driftcheck freeze using code_ref, replace
replace code = 1 if id == 4
driftcheck labels code using code_ref, id(id) nostop
assert r(changed) == 1
assert r(same) == 19
restore

* ==============================================================================
* Test 7: values within and outside the tolerance
* ==============================================================================
display as text "{hline 70}"
display as text "TEST 7: values"
sysuse nlsw88, clear
drop if missing(industry)
collapse (mean) wage, by(industry)
driftcheck freeze using wage_ref, note("mean wage by industry") replace
driftcheck values wage using wage_ref, id(industry)
assert r(N) == 12
assert r(within) == 12
assert r(outside) == 0
assert r(maxdiff) == 0
* a change far below the tolerance passes
replace wage = wage * (1 + 1e-9)
driftcheck values wage using wage_ref, id(industry)
assert r(within) == 12
* a change the default tolerance catches
sysuse nlsw88, clear
drop if missing(industry) | wage > 30
collapse (mean) wage, by(industry)
rcof `"driftcheck values wage using wage_ref, id(industry)"' == 9
driftcheck values wage using wage_ref, id(industry) nostop saving(val7, replace)
local out = r(outside)
assert `out' > 0 & `out' < 12
assert r(maxdiff) > 0
* a looser tolerance lets small drifts through
driftcheck values wage using wage_ref, id(industry) tolerance(1) nostop
assert r(outside) == 0
preserve
use val7, clear
assert _N == 12
confirm variable industry wage wage_ref difference status
count if status == "outside"
assert r(N) == `out'
assert reldif(difference, wage - wage_ref) < 1e-12 if !missing(difference)
restore
* a value missing now counts as drift
replace wage = . in 1
driftcheck values wage using wage_ref, id(industry) nostop
assert r(missing) == 1

* ==============================================================================
* Test 8: errors
* ==============================================================================
display as text "{hline 70}"
display as text "TEST 8: errors"
import delimited using "$pkgroot/driftcheck_rerun.csv", clear varnames(1) stringcols(2)
* an edited reference stops every comparison
rcof `"driftcheck labels barrier using edited_ref, id(id) nostop"' == 9
* reference or variable not found
rcof `"driftcheck labels barrier using no_such_file, id(id)"' == 601
rename barrier answer
rcof `"driftcheck labels answer using canary_ref, id(id)"' == 111
rename answer barrier
* id() must identify rows in memory and in the reference
preserve
expand 2 in 1
rcof `"driftcheck labels barrier using canary_ref, id(id)"' == 459
restore
* a string in one file and a number in the other
preserve
encode barrier, generate(b)
drop barrier
rename b barrier
rcof `"driftcheck labels barrier using canary_ref, id(id)"' == 109
restore
* option ranges and the subcommand
rcof `"driftcheck labels barrier using canary_ref, id(id) minagree(2)"' == 198
rcof `"driftcheck labels barrier using canary_ref, id(id) list(-1)"' == 198
rcof `"driftcheck compare barrier using canary_ref, id(id)"' == 198
rcof `"driftcheck values barrier using canary_ref, id(id)"' == 109

* --- clean up ----------------------------------------------------------------
cd "`c(tmpdir)'"
if c(os) == "Windows" {
    local w = subinstr("$dcw", "/", "\", .)
    shell rmdir /s /q "`w'"
}
else shell rm -rf "$dcw"

display as result "ALL DRIFTCHECK TESTS PASSED"
