* ==============================================================================
* battery_examples.do: test battery for driftcheck_examples.do
* Runs driftcheck_examples.do from a scratch folder and checks that it ends
* without error, returns to the starting folder, and writes nothing there.
* Then runs the code of each of the nine scenarios again and asserts its key
* r() results: the counts, the return codes of the checks meant to stop
* (r(9)), and the computed statistics, each against an independent
* calculation where one exists.  Also checks that the published column of
* driftcheck_published.csv equals the County Health Rankings & Roadmaps 2025
* file for the same state and measure, and that the illustrative llm_extract
* column differs from it only in the four rows the examples describe.
* Regression check: the "Terms that differ" and "Rows that differ" tables of
* estimates and values keep a space between columns when a number fills
* its column.
* Run from any scratch directory:
*   stata-mp -b do battery_examples.do "<package folder>"
* The CHR check reads $chrfile if set, else the book's copy of the file; it
* is skipped, with a note, when neither exists.
* Judge by the log: it ends with "BATTERY examples PASSED", and it has no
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
if `"$chrfile"' == "" {
    global chrfile "/Users/ebooth/Documents/GitHub/Book Manuscript:Applied Evaluation-Stata/code/data/chr_states_2025.csv"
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
global dcw "`tf'_examples"
mkdir "$dcw"
cd "$dcw"

* filehas: number of lines of a text file that contain a string
capture program drop filehas
program define filehas, rclass
    args fn text
    tempname fh
    local n 0
    file open `fh' using `"`fn'"', read text
    file read `fh' line
    while r(eof) == 0 {
        if strpos(`"`macval(line)'"', `"`text'"') local ++n
        file read `fh' line
    }
    file close `fh'
    return scalar n = `n'
end

* lineof: the first line of a text file that starts with a string
capture program drop lineof
program define lineof, rclass
    args fn text
    tempname fh
    local out ""
    file open `fh' using `"`fn'"', read text
    file read `fh' line
    while r(eof) == 0 {
        if substr(`"`macval(line)'"', 1, strlen(`"`text'"')) == `"`text'"' & `"`out'"' == "" {
            local out `"`macval(line)'"'
        }
        file read `fh' line
    }
    file close `fh'
    return local line `"`macval(out)'"'
end

* ==============================================================================
* Test 0: the walk-through runs end to end from an empty folder, returns to
* that folder, and writes nothing there
* ==============================================================================
mkdir run0
cd run0
local start `"`c(pwd)'"'
capture noisily do "$pkgroot/driftcheck_examples.do"
assert _rc == 0
assert `"`c(pwd)'"' == `"`start'"'
local left : dir . files "*"
assert `"`left'"' == ""
local leftd : dir . dirs "*"
assert `"`leftd'"' == ""
cd "$dcw"

* copies of the example files for the scenario tests below
foreach f in driftcheck_key.csv driftcheck_rerun.csv driftcheck_published.csv {
    copy "$pkgroot/`f'" "`f'", replace
}

* ==============================================================================
* Test a: codes an LLM assigned to case notes
* ==============================================================================
import delimited using driftcheck_key.csv, clear
driftcheck freeze using key_ref, note("barrier codes checked by hand") ///
    llm("gpt-4o-2024-08-06") replace
import delimited using driftcheck_rerun.csv, clear
capture noisily driftcheck barrier using key_ref, id(id) minagree(0.95) ///
    llm("gpt-4o-2024-08-06") saving("scorecard_barrier.xlsx", replace)
assert _rc == 9
assert r(stops) == 1
assert r(warnings) == 0
confirm file scorecard_barrier.xlsx
preserve
import excel using scorecard_barrier.xlsx, clear firstrow allstring
quietly count
assert r(N) >= 10
restore
driftcheck labels barrier using key_ref, id(id) minagree(0.95) list(10) nostop
assert r(N) == 20
assert r(same) == 16
assert r(changed) == 3
assert r(missing) == 1
assert reldif(r(agree), 0.8) < 1e-12
assert r(minagree) == 0.95
* the same counts by hand
preserve
rename barrier now
merge 1:1 id using key_ref, keepusing(barrier) nogenerate
quietly count if now == barrier
assert r(N) == 16
quietly count if now == "" & barrier != ""
assert r(N) == 1
restore

* ==============================================================================
* Test b: numbers an LLM pulled from a published report
* ==============================================================================
* the published column against the CHR&R 2025 file
capture confirm file `"$chrfile"'
if _rc {
    display as text "CHR check skipped: file not found"
}
else {
    import delimited using `"$chrfile"', clear asdouble stringcols(1)
    keep state median_income premature_death obesity uninsured child_poverty unemployment pct_rural
    foreach v in median_income premature_death obesity uninsured child_poverty unemployment pct_rural {
        rename `v' chr_`v'
    }
    quietly reshape long chr_, i(state) j(measure) string
    rename chr_ chr
    tempfile chr
    quietly save `chr'
    import delimited using driftcheck_published.csv, clear asdouble
    assert _N == 20
    isid item_id
    isid state measure
    merge 1:1 state measure using `chr', keep(master match)
    assert _merge == 3
    assert published == chr
    display as result "CHR check: 20 of 20 published values match the CHR&R 2025 file"
}

* the illustrative llm_extract column differs only in rows 2, 8, 9, 17
import delimited using driftcheck_published.csv, clear asdouble
assert llm_extract == published if !inlist(item_id, 2, 8, 9, 17)
assert llm_extract != published if inlist(item_id, 2, 8, 9, 17)
assert missing(llm_extract) if item_id == 17
assert llm_extract == round(published) if item_id == 2

preserve
keep item_id state measure unit published
rename published reported
driftcheck freeze using published_ref, note("20 CHR&R 2025 state values") replace
restore
keep item_id llm_extract
rename llm_extract reported
capture noisily driftcheck values reported using published_ref, id(item_id) list(10)
assert _rc == 9
assert r(N) == 20
assert r(within) == 16
assert r(outside) == 3
assert r(missing) == 1
assert reldif(r(maxdiff), 82052 - 80252) < 1e-9
capture noisily driftcheck values reported using published_ref, id(item_id) tolerance(0.001)
assert _rc == 9
assert r(within) == 17
assert r(outside) == 2
assert r(missing) == 1
* the rounding by hand: 0.1 of 7405.1 is within 0.1%; New York's 1800 of
* 82052 and Vermont's 596.6 of 7141.9 are not
assert abs(7405 - 7405.1) <= 0.001 * 7405.1
assert abs(80252 - 82052) > 0.001 * 82052
assert abs(7738.5 - 7141.9) > 0.001 * 7141.9
capture noisily driftcheck reported using published_ref, id(item_id) values ///
    tolerance(0.001) digits(1) nostop
assert _rc == 0
assert r(stops) == 1
assert r(warnings) == 0

* regression: the table of rows that differ keeps a space between columns
capture log close _bx
log using values_rows.txt, text replace name(_bx)
capture noisily driftcheck values reported using published_ref, id(item_id) list(10)
log close _bx
lineof values_rows.txt "  9 "
assert wordcount(`"`r(line)'"') == 4

* ==============================================================================
* Test c: administrative data points the LLM looked up or computed
* ==============================================================================
sysuse auto, clear
quietly summarize price if foreign == 0, meanonly
local v1 = r(mean)
quietly summarize price if foreign == 1, meanonly
local v2 = r(mean)
quietly count
local v3 = r(N)
quietly count if foreign == 1
local v4 = r(N)
quietly summarize mpg, meanonly
local v5 = r(mean)
quietly summarize weight, meanonly
local v6 = r(max)
* the figures against tabstat
quietly tabstat price, by(foreign) statistics(mean) save
assert reldif(`v1', el(r(Stat1), 1, 1)) < 1e-12
assert reldif(`v2', el(r(Stat2), 1, 1)) < 1e-12
assert `v3' == 74
assert `v4' == 22
assert `v6' == 4840
clear
quietly set obs 6
generate byte item_id = _n
generate double reported = .
forvalues i = 1/6 {
    quietly replace reported = `v`i'' in `i'
}
driftcheck freeze using agency_ref, replace
clear
input byte item_id double reported
1 6072.42
2 6384.68
3 74
4 24
5 21.3
6 4840
end
capture noisily driftcheck values reported using agency_ref, id(item_id)
assert _rc == 9
assert r(within) == 4
assert r(outside) == 2
assert r(maxdiff) == 2
* by hand: the prices rounded to the cent are within 1e-6 x |reference|
assert abs(6072.42 - `v1') <= 1e-6 * `v1'
assert abs(6384.68 - `v2') <= 1e-6 * `v2'
assert abs(21.3 - `v5') > 1e-6 * `v5'
capture noisily driftcheck values reported using agency_ref, id(item_id) tolerance(0.001)
assert _rc == 9
assert r(within) == 5
assert r(outside) == 1

* ==============================================================================
* Test d: results from code the LLM wrote
* ==============================================================================
sysuse auto, clear
regress price mpg weight foreign
driftcheck estimates freeze using estimates_ref, note("price model, reviewed") replace
regress price mpg weight foreign
capture noisily driftcheck estimates using estimates_ref
assert _rc == 0
assert r(N_terms_outside) == 0
assert r(N_se_outside) == 0
assert r(terms_unmatched) == 0
regress price mpg weight foreign if !missing(rep78)
assert e(N) == 69
* regression: the table of terms that differ keeps a space between columns
* (before the fix, "-5853.695656-6639.010119" ran together on the _cons row)
capture log close _bx
log using est_terms.txt, text replace name(_bx)
capture noisily driftcheck estimates using estimates_ref
local rc = _rc
local nout = r(N_terms_outside)
local nunm = r(terms_unmatched)
log close _bx
* log close clears r(), so the results were saved first
assert `rc' == 9
assert `nout' == 4
assert `nunm' == 0
lineof est_terms.txt "  _cons "
assert wordcount(`"`r(line)'"') == 4
filehas est_terms.txt "-5853.695656-"
assert r(n) == 0
regress price mpg weight foreign headroom
capture noisily driftcheck estimates using estimates_ref
assert _rc == 9
assert r(terms_unmatched) == 1
assert reldif(r(jaccard), 4 / 5) < 1e-12

* ==============================================================================
* Test e: a do-file the LLM edited
* ==============================================================================
tempname fh
file open `fh' using "boot_reviewed.do", write replace
file write `fh' "version 16.0" _n
file write `fh' "set seed 20261220" _n
file write `fh' "sysuse auto, clear" _n
file write `fh' "bootstrap _b, reps(200): regress price mpg weight" _n
file close `fh'
file open `fh' using "boot_edited.do", write replace
file write `fh' "version 16.0" _n
file write `fh' "sysuse auto, clear" _n
file write `fh' "bootstrap _b, reps(200): regress price mpg weight" _n
file close `fh'
driftcheck code boot_reviewed.do, freeze(boot_code_ref) replace
assert `"`r(seeds)'"' == "20261220"
assert r(draws) == 1
capture noisily driftcheck code boot_reviewed.do, compare(boot_code_ref)
assert _rc == 0
capture noisily driftcheck code boot_edited.do, compare(boot_code_ref)
assert _rc == 9
assert `"`r(seeds)'"' == ""
assert r(draws) == 1

* ==============================================================================
* Test f: a downloaded file
* ==============================================================================
sysuse auto, clear
keep make price mpg
export delimited using agency_extract.csv, replace
driftcheck file agency_extract.csv, freeze(extract_ref) replace
local h0 `"`r(hash)'"'
* the hash against Python's hashlib
python: import hashlib; from sfi import Macro; Macro.setLocal("hp", hashlib.sha256(open("agency_extract.csv", "rb").read()).hexdigest())
assert `"`h0'"' == `"`hp'"'
capture noisily driftcheck file agency_extract.csv, check(extract_ref)
assert _rc == 0
assert r(same) == 1
quietly replace price = price + 1 in 1
export delimited using agency_extract.csv, replace
capture noisily driftcheck file agency_extract.csv, check(extract_ref)
assert _rc == 9
assert r(same) == 0
file open `fh' using "agency_extract.csv", write replace
file write `fh' "<!DOCTYPE html><html><head><title>429 Too Many Requests</title></head></html>" _n
file close `fh'
capture noisily driftcheck file agency_extract.csv
assert _rc == 9

* ==============================================================================
* Test g: survey weights an LLM helped build
* ==============================================================================
sysuse auto, clear
quietly count if foreign == 1
local nfor = r(N)
generate double w = cond(foreign == 1, 0.5 * _N / `nfor', 0.5 * _N / (_N - `nfor'))
* the weighted share of foreign cars by hand
quietly summarize w if foreign == 1
local sf = r(sum)
quietly summarize w
assert reldif(`sf' / r(sum), 0.5) < 1e-12
driftcheck weights freeze w using weights_ref, margins(foreign) replace
capture noisily driftcheck weights w using weights_ref, margins(foreign)
assert _rc == 0
assert r(margins_differ) == 0
local ess = r(ess)
* Kish effective sample size by hand
quietly summarize w
local s1 = r(sum)
tempvar w2
quietly generate double `w2' = w^2
quietly summarize `w2'
assert reldif(`ess', `s1'^2 / r(sum)) < 1e-9
quietly replace w = cond(foreign == 1, 0.6 * _N / `nfor', 0.4 * _N / (_N - `nfor'))
capture noisily driftcheck weights w using weights_ref, margins(foreign)
assert _rc == 9
assert r(margins_differ) == 2

* ==============================================================================
* Test h: replicate runs
* ==============================================================================
import delimited using driftcheck_key.csv, clear
keep id barrier
set seed 20261220
local codes transport childcare schedule none other
forvalues r = 2/5 {
    generate str9 run`r' = barrier
    quietly replace run`r' = word("`codes'", runiformint(1, 5)) if runiform() < 0.10
}
driftcheck freeze using replicate_ref, answer(barrier) replicates(run2 run3 run4 run5) replace
local bp = r(band_p)
* p0 by hand: the mean agreement of the four runs with barrier
local tot 0
forvalues r = 2/5 {
    quietly count if run`r' == barrier
    local tot = `tot' + r(N)
}
assert reldif(`bp', `tot' / 80) < 1e-12
assert reldif(`bp', 0.9) < 1e-12
keep id barrier
generate str9 now = barrier
quietly replace now = word("`codes'", runiformint(1, 5)) if runiform() < 0.10
preserve
drop barrier
rename now barrier
capture noisily driftcheck labels barrier using replicate_ref, id(id)
assert _rc == 0
assert r(same) == 18
* the lower-tail p-value by hand: P(X <= 18) under binomial(20, p0)
assert reldif(r(p_low), binomial(20, 18, `bp')) < 1e-9
capture noisily driftcheck labels barrier using replicate_ref, id(id) minagree(0.95)
assert _rc == 9
restore
drop now
quietly replace barrier = "other" if runiform() < 0.5
capture noisily driftcheck labels barrier using replicate_ref, id(id)
assert _rc == 9
assert r(same) == 11
assert r(p_low) < 0.05
assert reldif(r(p_low), binomial(20, 11, `bp')) < 1e-9

* ==============================================================================
* Test i: how many test items you need
* ==============================================================================
capture log close _bx
log using power_out.txt, text replace name(_bx)
driftcheck power, n(20 30 50 100) p0(0.95) drop(0.10)
local nfound = r(n)
log close _bx
filehas power_out.txt "13.9%"
assert r(n) == 1
filehas power_out.txt "5.8%"
assert r(n) == 1
* the rows needed by hand: the smallest n at which the largest significantly
* low count under 0.95 has probability 0.80 or more under 0.85
mata:
    found = .
    for (n = 5; n <= 2000; n++) {
        x = (0..n)
        c = select(x, binomial(n, x, 0.95) :<= 0.05)
        if (cols(c)) {
            if (binomial(n, max(c), 0.85) >= 0.80) {
                found = n
                break
            }
        }
    }
    st_local("nhand", strofreal(found))
end
assert `nfound' == `nhand'

cd "$pkgroot"
display as result "BATTERY examples PASSED"
