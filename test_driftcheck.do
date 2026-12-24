* ==============================================================================
* test_driftcheck.do: test battery for the driftcheck package
* Run from any scratch directory:
*   stata-mp -b do "<package folder>/test_driftcheck.do" "<package folder>"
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
global dcw "`tf'_tests"
mkdir "$dcw"
cd "$dcw"

* ==============================================================================
* Test 1: freeze saves the data, signs it, and leaves memory alone
* ==============================================================================
display as text "{hline 70}"
display as text "TEST 1: freeze"
import delimited using "$pkgroot/driftcheck_key.csv", clear varnames(1)
assert _N == 20
datasignature
local before "`r(datasignature)'"
local fname "`c(filename)'"
driftcheck freeze using key_ref, note("barrier codes, checked by hand")
assert "`r(file)'" == "key_ref.dta"
assert "`r(note)'" == "barrier codes, checked by hand"
assert "`r(frozen)'" != ""
assert "`r(datasignature)'" != ""
confirm file key_ref.dta
* memory is unchanged: same data, no new characteristics
datasignature
assert "`r(datasignature)'" == "`before'"
local c : char _dta[driftcheck_frozen]
assert "`c'" == ""
* a frozen file is replaced only with replace
rcof `"driftcheck freeze using key_ref"' == 602
driftcheck freeze using key_ref.dta, note("barrier codes, checked by hand") replace
* nothing to freeze
preserve
drop _all
rcof `"driftcheck freeze using empty_ref"' == 2000
restore
* the saved file carries its provenance
preserve
use key_ref, clear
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
driftcheck describe using key_ref
assert r(N) == 20
assert r(signed) == 1
assert r(changed) == 0
assert "`r(note)'" == "barrier codes, checked by hand"
* edit the reference by hand, without freezing it again
preserve
use key_ref, clear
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
driftcheck labels barrier using key_ref, id(id) minagree(1)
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
* no threshold and no replicate runs: driftcheck asks for one
rcof `"driftcheck labels barrier using key_ref, id(id)"' == 198
* minagree(1): any change stops the run
rcof `"driftcheck labels barrier using key_ref, id(id) minagree(1)"' == 9
driftcheck labels barrier using key_ref, id(id) minagree(0.75)
assert r(N) == 20
assert r(same) == 16
assert r(changed) == 3
assert r(missing) == 1
assert r(new) == 0
assert reldif(r(agree), 0.80) < 1e-12
assert r(minagree) == 0.75
local k = r(kappa)
rcof `"driftcheck labels barrier using key_ref, id(id) minagree(0.95)"' == 9
driftcheck labels barrier using key_ref, id(id) minagree(0.95) nostop list(2)
assert r(changed) == 3
* the kappa matches official kap on the 19 rows answered both times
preserve
rename barrier now
merge 1:1 id using key_ref, keepusing(barrier) nogenerate
drop if now == ""
encode barrier, generate(b1) label(bl)
encode now, generate(b2) label(bl)
kap b1 b2
assert reldif(r(kappa), `k') < 1e-12
restore
* saving() keeps one row per id with a status
driftcheck labels barrier using key_ref, id(id) minagree(0.5) saving(lab4, replace)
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
driftcheck labels barrier using key_ref, id(id) minagree(1) nostop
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
use key_ref, clear
encode barrier, generate(code)
keep id code
driftcheck freeze using code_ref, replace
replace code = 1 if id == 4
driftcheck labels code using code_ref, id(id) minagree(1) nostop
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
rcof `"driftcheck labels barrier using edited_ref, id(id) minagree(1) nostop"' == 9
* an unsigned reference is refused unless allowunsigned is given
rcof `"driftcheck labels barrier using plain_ref, id(id) minagree(0.5)"' == 9
driftcheck labels barrier using plain_ref, id(id) minagree(0.5) allowunsigned
assert r(same) == 16
* reference or variable not found
rcof `"driftcheck labels barrier using no_such_file, id(id) minagree(1)"' == 601
rename barrier answer
rcof `"driftcheck labels answer using key_ref, id(id) minagree(1)"' == 111
rename answer barrier
* id() must identify rows in memory and in the reference
preserve
expand 2 in 1
rcof `"driftcheck labels barrier using key_ref, id(id) minagree(1)"' == 459
restore
* a string in one file and a number in the other
preserve
encode barrier, generate(b)
drop barrier
rename b barrier
rcof `"driftcheck labels barrier using key_ref, id(id) minagree(1)"' == 109
restore
* option ranges and the subcommand
rcof `"driftcheck labels barrier using key_ref, id(id) minagree(2)"' == 198
rcof `"driftcheck labels barrier using key_ref, id(id) minagree(1) list(-1)"' == 198
rcof `"driftcheck compare barrier using key_ref, id(id)"' == 198
rcof `"driftcheck values barrier using key_ref, id(id)"' == 109

* ==============================================================================
* Test 9: confidence intervals, the exact bound, and AC1
* ==============================================================================
display as text "{hline 70}"
display as text "TEST 9: intervals and AC1"
import delimited using "$pkgroot/driftcheck_key.csv", clear varnames(1)
driftcheck labels barrier using key_ref, id(id) minagree(1)
* all 20 agree: the one-sided 95% exact bound on the change rate is 1 - 0.05^(1/20)
assert reldif(r(diff_ub), 1 - 0.05^(1/20)) < 1e-6
assert r(agree_ub) == 1
import delimited using "$pkgroot/driftcheck_rerun.csv", clear varnames(1) stringcols(2)
driftcheck labels barrier using key_ref, id(id) minagree(0.5)
local lb = r(agree_lb)
local ub = r(agree_ub)
local ac1 = r(ac1)
cii proportions 20 16, wilson
assert reldif(`lb', r(lb)) < 1e-12
assert reldif(`ub', r(ub)) < 1e-12
* AC1 by hand on the 19 rows answered both times
preserve
rename barrier now
merge 1:1 id using key_ref, keepusing(barrier) nogenerate
drop if now == ""
local n = _N
count if now == barrier
local pa = r(N) / `n'
levelsof barrier, local(c1)
levelsof now, local(c2)
local cats : list c1 | c2
local K : word count `cats'
local pe 0
foreach c of local cats {
    count if barrier == "`c'"
    local p1 = r(N) / `n'
    count if now == "`c'"
    local p2 = r(N) / `n'
    local pe = `pe' + ((`p1' + `p2') / 2) * (1 - (`p1' + `p2') / 2)
}
local pe = `pe' / (`K' - 1)
assert reldif(`ac1', (`pa' - `pe') / (1 - `pe')) < 1e-12
restore

* ==============================================================================
* Test 10: replicate runs set the band; the test runs in both directions
* ==============================================================================
display as text "{hline 70}"
display as text "TEST 10: replicate runs"
import delimited using "$pkgroot/driftcheck_key.csv", clear varnames(1)
* three replicate runs of the same LLM version, each with a few changed answers
generate rep1 = barrier
replace rep1 = "other" if inlist(id, 2, 5)
generate rep2 = barrier
replace rep2 = "other" if inlist(id, 2, 6, 9)
generate rep3 = barrier
replace rep3 = "none" if inlist(id, 1, 3, 7, 8)
driftcheck freeze using band_ref, answer(barrier) replicates(rep1 rep2 rep3) replace
local p0 = r(band_p)
local mn = r(band_min)
assert r(band_R) == 3
local s 0
local m 1
foreach r in rep1 rep2 rep3 {
    count if `r' == barrier
    local s = `s' + r(N)
    local m = min(`m', r(N) / 20)
}
assert reldif(`p0', `s' / 60) < 1e-12
assert reldif(`mn', `m') < 1e-12
* identical answers: very unlikely if the LLM varies as much as the replicates
driftcheck labels barrier using band_ref, id(id) nostop
assert reldif(r(p_high), `p0'^20) < 1e-12
assert r(too_high) == (`p0'^20 < 0.05)
* the rerun: 16 of 20 agree
import delimited using "$pkgroot/driftcheck_rerun.csv", clear varnames(1) stringcols(2)
driftcheck labels barrier using band_ref, id(id) nostop
assert reldif(r(p_low), 1 - binomialtail(20, 17, `p0')) < 1e-12
* a rerun far below the band stops
replace barrier = "none" if id <= 8
rcof `"driftcheck labels barrier using band_ref, id(id)"' == 9

* ==============================================================================
* Test 11: gold answers, a sealed holdout, canaries, margins, and settings
* ==============================================================================
display as text "{hline 70}"
display as text "TEST 11: silent-drift checks"
import delimited using "$pkgroot/driftcheck_key.csv", clear varnames(1)
generate gold = barrier
replace gold = "other" if id == 4
generate byte holdout = id > 15
generate byte canary = inlist(id, 11, 12)
generate double margin = 0.9
generate double prob = 0.9
driftcheck freeze using sil_ref, llm("gpt-x-2026-01-01") prompt("Classify the barrier.") ///
    temperature("0") replace
import delimited using "$pkgroot/driftcheck_rerun.csv", clear varnames(1) stringcols(2)
generate double margin = cond(id <= 10, 0.5, 0.9)
generate double prob = 0.9
driftcheck labels barrier using sil_ref, id(id) minagree(0.5) gold(gold) holdout(holdout) ///
    canary(canary) margin(margin) prob(prob) llm("gpt-x-2026-06-01") ///
    prompt("Classify the barrier.") temperature("0")
* gold: the reference matches gold on 19 rows; now matches on 15 (16 same, minus id 4)
assert reldif(r(gold_ref), 19/20) < 1e-12
assert reldif(r(gold_now), 15/20) < 1e-12
* holdout rows 16-20: 16 missing and 20 changed, so 3 of 5; the other 15: 13 of 15
assert reldif(r(agree_holdout), 3/5) < 1e-12
assert reldif(r(agree_working), 13/15) < 1e-12
assert r(canary_failed) == 1
assert r(margin_p) < 0.05
assert !missing(r(brier_now), r(brier_ref))
* warnings: holdout gap, canary, margins, and the llm setting
assert r(warnings) == 4
rcof `"driftcheck labels barrier using sil_ref, id(id) minagree(0.5) prob(prob)"' == 198

* ==============================================================================
* Test 12: digit checks on values
* ==============================================================================
display as text "{hline 70}"
display as text "TEST 12: digits"
clear
set seed 20261220
set obs 60
generate id = _n
generate double x = round(runiform() * 1000, 0.01)
driftcheck freeze using dig_ref, replace
driftcheck values x using dig_ref, id(id) digits(2)
assert r(warnings) == 0
* now most values end in 0 or 5, as if rounded or typed by hand
replace x = round(x, 0.05)
driftcheck values x using dig_ref, id(id) digits(2) tolerance(0.001) nostop
assert r(p_heap) < 0.05
assert r(warnings) >= 1

* ==============================================================================
* Test 13: estimates
* ==============================================================================
display as text "{hline 70}"
display as text "TEST 13: estimates"
sysuse auto, clear
regress price mpg weight foreign
driftcheck estimates freeze using est_ref, replace
driftcheck estimates using est_ref
assert r(N_terms_outside) == 0
assert r(sign_changes) == 0
assert r(jaccard) == 1
* a different sample stops
regress price mpg weight foreign if rep78 < .
rcof `"driftcheck estimates using est_ref"' == 9
* robust standard errors move the SEs but not the coefficients
regress price mpg weight foreign, vce(robust)
driftcheck estimates using est_ref, nostop
assert r(N_terms_outside) == 0
assert r(N_se_outside) > 0
* a dropped term stops
regress price mpg weight
rcof `"driftcheck estimates using est_ref"' == 9
* logit: convergence and iterations are compared too
logit foreign mpg weight
driftcheck estimates freeze using est_logit, replace
logit foreign mpg weight
driftcheck estimates using est_logit
logit foreign mpg weight, iterate(1)
rcof `"driftcheck estimates using est_logit"' == 9

* ==============================================================================
* Test 14: weights
* ==============================================================================
display as text "{hline 70}"
display as text "TEST 14: weights"
sysuse nlsw88, clear
generate double w = 1
* rake to the sample margins of race and married (one pass is enough for a check)
foreach m in race married {
    tempvar t s
    egen double `t' = total(w), by(`m')
    egen double `s' = total(1), by(`m')
    replace w = w * `s' / `t'
}
driftcheck weights freeze w using w_ref, margins(race married) replace
driftcheck weights w using w_ref, margins(race married)
assert r(margins_differ) == 0
* weights that no longer hit the margins stop
replace w = w * 3 if race == 2
rcof `"driftcheck weights w using w_ref, margins(race married)"' == 9
* a few extreme weights: the effective sample size falls
replace w = w / 3 if race == 2
replace w = 40 in 1/10
driftcheck weights w using w_ref, nostop
assert r(warnings) >= 1

* ==============================================================================
* Test 15: code: random-number settings in a do-file
* ==============================================================================
display as text "{hline 70}"
display as text "TEST 15: code"
tempname fh
file open `fh' using noseed.do, write text replace
file write `fh' "sysuse auto, clear" _n "bootstrap r(mean), reps(200): summarize price" _n
file close `fh'
rcof `"driftcheck code noseed.do"' == 9
file open `fh' using seed.do, write text replace
file write `fh' "version 18" _n "set seed 12345" _n "sysuse auto, clear" _n ///
    "* a comment that mentions bootstrap" _n "bootstrap r(mean), reps(200): summarize price" _n
file close `fh'
driftcheck code seed.do, freeze(code_ref) replace
assert "`r(seeds)'" == "12345"
assert r(draws) == 1
driftcheck code seed.do, compare(code_ref)
* the LLM rewrote the do-file with another seed
file open `fh' using seed.do, write text replace
file write `fh' "version 18" _n "set seed 42" _n "sysuse auto, clear" _n ///
    "bootstrap r(mean), reps(500): summarize price" _n
file close `fh'
rcof `"driftcheck code seed.do, compare(code_ref)"' == 9
* a draw before the seed, and an old version without set rng
file open `fh' using late.do, write text replace
file write `fh' "version 13" _n "generate u = runiform()" _n "set seed 1" _n
file close `fh'
driftcheck code late.do
assert r(warnings) == 2

* ==============================================================================
* Test 16: file: a downloaded file against its frozen checksum
* ==============================================================================
display as text "{hline 70}"
display as text "TEST 16: file"
sysuse auto, clear
export delimited using cars.csv, replace
driftcheck file cars.csv, freeze(cars_ref) replace
driftcheck file cars.csv, check(cars_ref)
assert r(same) == 1
replace price = price + 1 in 1
export delimited using cars.csv, replace
rcof `"driftcheck file cars.csv, check(cars_ref)"' == 9
driftcheck file cars.csv, check(cars_ref) allowchange
assert r(same) == 0
* a download that saved an error page instead of data
file open `fh' using bad.csv, write text replace
file write `fh' "<!DOCTYPE html><html><body>429 Too Many Requests</body></html>" _n
file close `fh'
rcof `"driftcheck file bad.csv, freeze(bad_ref)"' == 9
rcof `"driftcheck file bad.csv"' == 9

* ==============================================================================
* Test 17: invariance across rewordings of the prompt
* ==============================================================================
display as text "{hline 70}"
display as text "TEST 17: invariance"
clear
input id variant str10 label
1 1 "a"
1 2 "a"
1 3 "a"
2 1 "b"
2 2 "b"
2 3 "c"
3 1 "c"
3 2 "c"
3 3 "c"
end
driftcheck invariance label, id(id) variant(variant) minagree(0.5)
assert r(N) == 3
assert r(consistent) == 2
rcof `"driftcheck invariance label, id(id) variant(variant) minagree(0.9)"' == 9

* ==============================================================================
* Test 18: power
* ==============================================================================
display as text "{hline 70}"
display as text "TEST 18: power"
driftcheck power, p0(0.95) drop(0.15)
local n = r(n)
assert `n' < .
* check the reported n by brute force
local crit -1
forvalues x = 0/`n' {
    if 1 - binomialtail(`n', `x' + 1, 0.95) <= 0.05 local crit `x'
}
assert 1 - binomialtail(`n', `crit' + 1, 0.80) >= 0.80

* ==============================================================================
* Test 19: the hash-chained log
* ==============================================================================
display as text "{hline 70}"
display as text "TEST 19: log"
capture erase checks.log
import delimited using "$pkgroot/driftcheck_rerun.csv", clear varnames(1) stringcols(2)
driftcheck labels barrier using key_ref, id(id) minagree(0.5) log(checks.log)
driftcheck labels barrier using key_ref, id(id) minagree(0.5) log(checks.log)
sysuse auto, clear
regress price mpg weight foreign
driftcheck estimates using est_ref, log(checks.log)
driftcheck verifylog using checks.log
assert r(N) == 3
assert r(broken) == 0
* change one character in the second entry
tempname in out
file open `in' using checks.log, read text
file open `out' using checks2.log, write text replace
local k 0
file read `in' line
while r(eof) == 0 {
    if substr(`"`macval(line)'"', 1, 1) != "#" local ++k
    if `k' == 2 & substr(`"`macval(line)'"', 1, 1) != "#" local line = subinstr(`"`macval(line)'"', "pass", "stop", 1)
    file write `out' `"`macval(line)'"' _n
    file read `in' line
}
file close `in'
file close `out'
rcof `"driftcheck verifylog using checks2.log"' == 9

* ==============================================================================
* Test 20: the scorecard
* ==============================================================================
display as text "{hline 70}"
display as text "TEST 20: scorecard"
import delimited using "$pkgroot/driftcheck_rerun.csv", clear varnames(1) stringcols(2)
generate double margin = 0.9
generate double prob = 0.9
rcof `"driftcheck scorecard barrier using sil_ref, id(id) minagree(0.95)"' == 9
driftcheck barrier using sil_ref, id(id) minagree(0.95) gold(gold) holdout(holdout) ///
    canary(canary) llm("gpt-x-2026-01-01") nostop saving(score.xlsx, replace)
assert r(stops) == 1
assert r(warnings) >= 2
confirm file score.xlsx
driftcheck scorecard barrier using band_ref, id(id) nostop saving(score.csv, replace)
assert r(stops) == 0
* values mode
clear
set obs 60
generate id = _n
generate double x = 100 + _n / 7
driftcheck freeze using sv_ref, replace
driftcheck scorecard x using sv_ref, id(id) values digits(2)
assert r(stops) == 0
replace x = x + 1 in 1/3
rcof `"driftcheck scorecard x using sv_ref, id(id) values"' == 9
* Stata needs Python for every subcommand; this run has it
python: print("python available")

* --- clean up ----------------------------------------------------------------
cd "`c(tmpdir)'"
if c(os) == "Windows" {
    local w = subinstr("$dcw", "/", "\", .)
    shell rmdir /s /q "`w'"
}
else shell rm -rf "$dcw"

display as result "ALL DRIFTCHECK TESTS PASSED"
