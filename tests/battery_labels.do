* ==============================================================================
* battery_labels.do: test battery for driftcheck labels (driftcheck 0.2.0)
* Tests every core option of driftcheck labels: minagree(), alpha(), level(),
* list(), nostop, saving(), allowunsigned, and the replicate-run test against
* a reference frozen with answer() and replicates().  It covers string,
* numeric, and value-labelled codes; one- and two-variable id(); missing
* answers; new and dropped rows; a single category; all and no agreement.
* Each returned r() result is checked against an independent calculation:
* cii proportions (wilson, exact), invbinomial(), kap, symmetry, binomial(),
* and kappa and AC1 computed by hand in Mata.
* Run from any scratch directory:
*   stata-mp -b do battery_labels.do "<package folder>"
* Judge by the log: it ends with "BATTERY labels PASSED" and has no failed
* assertion.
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
global dcw "`tf'_labels"
mkdir "$dcw"
cd "$dcw"

* ==============================================================================
* helpers
* ==============================================================================

* near a b: equal to 1e-9 relative difference, or both missing
capture program drop near
program define near
    args a b tol
    if "`tol'" == "" local tol 1e-9
    if missing(`a') & missing(`b') exit
    if missing(`a') | missing(`b') | reldif(`a', `b') >= `tol' {
        display as error "near: `a' and `b' differ"
        exit 9
    }
end

* grab: copy the r() results of driftcheck labels into globals G_*
global STATS N same changed missing new agree agree_lb agree_ub agree_lb_exact ///
    agree_ub_exact diff_ub kappa ac1 p_sm minagree warnings too_high p_low p_high band_p
capture program drop grab
program define grab
    foreach s of global STATS {
        global G_`s' = r(`s')
    }
end

* Cohen's kappa and Gwet's AC1 by hand, from two numeric code vectors
mata:
void kac(string scalar v1, string scalar v2)
{
    real colvector a, b, cats
    real scalar K, k, po, pek, peg, p1, p2, pi
    a = st_data(., v1)
    b = st_data(., v2)
    cats = uniqrows(a \ b)
    K = rows(cats)
    po = mean(a :== b)
    pek = 0
    peg = 0
    for (k = 1; k <= K; k++) {
        p1 = mean(a :== cats[k])
        p2 = mean(b :== cats[k])
        pek = pek + p1 * p2
        pi = (p1 + p2) / 2
        peg = peg + pi * (1 - pi)
    }
    st_local("kk", (pek < 1 ? strofreal((po - pek) / (1 - pek), "%21.17g") : "."))
    st_local("ka", (K > 1 ? strofreal((po - peg / (K - 1)) / (1 - peg / (K - 1)), "%21.17g") : "."))
    st_local("kK", strofreal(K))
}
end

* indep: every count and statistic of driftcheck labels, computed separately
capture program drop indep
program define indep, rclass
    syntax varname using/ , ID(varlist) [LEVel(cilevel)]
    local v `varlist'
    preserve
    keep `id' `v'
    rename `v' now__
    tempfile cur
    quietly save `"`cur'"'
    quietly use `"`using'"', clear
    keep `id' `v'
    rename `v' ref__
    * master = reference, using = now: _merge 1 dropped, 2 new, 3 both
    quietly merge 1:1 `id' using `"`cur'"'
    capture confirm string variable ref__
    local isstr = !_rc
    if `isstr' {
        quietly generate byte mr__ = _merge == 2 | strtrim(ref__) == ""
        quietly generate byte mn__ = _merge == 1 | strtrim(now__) == ""
    }
    else {
        quietly generate byte mr__ = _merge == 2 | missing(ref__)
        quietly generate byte mn__ = _merge == 1 | missing(now__)
    }
    quietly count if _merge == 2
    local new = r(N)
    quietly count if _merge != 2
    local N = r(N)
    quietly count if _merge == 3 & ((!mn__ & !mr__ & now__ == ref__) | (mn__ & mr__))
    local same = r(N)
    quietly count if _merge == 3 & !mn__ & (mr__ | now__ != ref__)
    local changed = r(N)
    quietly count if _merge == 1 | (_merge == 3 & mn__ & !mr__)
    local missing = r(N)
    assert `same' + `changed' + `missing' == `N'
    quietly cii proportions `N' `same', wilson level(`level')
    return scalar agree_lb = r(lb)
    return scalar agree_ub = r(ub)
    quietly cii proportions `N' `same', exact level(`level')
    return scalar agree_lb_exact = r(lb)
    return scalar agree_ub_exact = r(ub)
    * one-sided exact (Clopper-Pearson) upper bound on the change rate: the
    * rate pc with P(changes <= N - same | pc) = 1 - level/100
    if `same' == 0 local dub 1
    else local dub = invbinomial(`N', `N' - `same', (100 - `level') / 100)
    * kappa, AC1, Stuart-Maxwell on rows answered both times
    quietly keep if _merge == 3 & !mn__ & !mr__
    local kappa .
    local ac1 .
    local psm .
    if _N > 1 {
        if `isstr' {
            quietly encode ref__, generate(cr__) label(L__)
            quietly encode now__, generate(cn__) label(L__)
        }
        else {
            quietly generate double cr__ = ref__
            quietly generate double cn__ = now__
        }
        mata: kac("cr__", "cn__")
        local kappa `kk'
        * official kap agrees with the hand kappa whenever it runs
        capture quietly kap cr__ cn__
        if !_rc & !missing(`kk') {
            if reldif(r(kappa), `kk') > 1e-9 {
                display as error "indep: kap and the hand kappa differ"
                exit 9
            }
        }
        if `kK' > 1 {
            local ac1 `ka'
            capture quietly symmetry cr__ cn__
            if !_rc local psm = r(p_sm)
        }
    }
    return scalar N = `N'
    return scalar same = `same'
    return scalar changed = `changed'
    return scalar missing = `missing'
    return scalar new = `new'
    return scalar agree = `same' / `N'
    return scalar diff_ub = `dub'
    return scalar kappa = `kappa'
    return scalar ac1 = `ac1'
    return scalar p_sm = `psm'
end

* checkall: compare the grabbed driftcheck results with indep
capture program drop checkall
program define checkall
    syntax varname using/ , ID(varlist) [LEVel(cilevel)]
    indep `varlist' using `"`using'"', id(`id') level(`level')
    foreach s in N same changed missing new {
        if r(`s') != ${G_`s'} {
            display as error "checkall: r(`s') is ${G_`s'}, independent value " r(`s')
            exit 9
        }
    }
    foreach s in agree agree_lb agree_ub agree_lb_exact agree_ub_exact diff_ub kappa ac1 p_sm {
        local x = r(`s')
        capture noisily near ${G_`s'} `x'
        if _rc {
            display as error "checkall: r(`s') differs"
            exit 9
        }
    }
end

* logcount file pattern [1]: lines of a text log that contain pattern
* (with 1, lines that begin with it)
capture program drop logcount
program define logcount, rclass
    args file pattern start
    tempname fh
    local n 0
    file open `fh' using `"`file'"', read text
    file read `fh' line
    while r(eof) == 0 {
        local at = strpos(`"`macval(line)'"', `"`pattern'"')
        if ("`start'" == "1" & `at' == 1) | ("`start'" != "1" & `at' > 0) local ++n
        file read `fh' line
    }
    file close `fh'
    return scalar n = `n'
end

* the reference and the rerun shipped with the package
import delimited using "$pkgroot/driftcheck_key.csv", clear varnames(1)
keep id barrier
driftcheck freeze using key_ref, replace
save key_plain, replace
* key_plain.dta is saved with -save- so has no data signature of its own
use key_plain, clear
char _dta[datasignature_si]
char _dta[driftcheck_frozen]
save key_plain, replace

* ==============================================================================
* Test labels-1: identical answers with default alpha(), level(), list()
* Verifies every r() result against indep, plus kappa = AC1 = 1, the closed
* form exact bound 1 - 0.05^(1/20), r(minagree), no warnings, data unchanged.
* ==============================================================================
display as text "{hline 70}" _n "TEST labels-1: identical answers, defaults"
import delimited using "$pkgroot/driftcheck_key.csv", clear varnames(1)
keep id barrier
datasignature
local before "`r(datasignature)'"
driftcheck labels barrier using key_ref, id(id) minagree(1)
grab
checkall barrier using key_ref, id(id)
assert $G_N == 20 & $G_same == 20 & $G_changed == 0 & $G_missing == 0 & $G_new == 0
assert $G_agree == 1 & $G_agree_ub == 1 & $G_agree_ub_exact == 1
near $G_kappa 1
near $G_ac1 1
near $G_diff_ub `=1 - 0.05^(1/20)' 1e-7
assert $G_minagree == 1 & $G_warnings == 0 & $G_too_high == 0
assert missing($G_p_low) & missing($G_p_high) & missing($G_band_p)
datasignature
assert "`r(datasignature)'" == "`before'"

* ==============================================================================
* Test labels-2: the shipped rerun (16 same, 3 changed, 1 missing)
* Verifies counts, Wilson and exact intervals, diff_ub, kappa, AC1, p_sm.
* ==============================================================================
display as text "{hline 70}" _n "TEST labels-2: shipped rerun"
import delimited using "$pkgroot/driftcheck_rerun.csv", clear varnames(1) stringcols(2)
datasignature
local rerun "`r(datasignature)'"
driftcheck labels barrier using key_ref, id(id) minagree(0.5)
grab
checkall barrier using key_ref, id(id)
assert $G_same == 16 & $G_changed == 3 & $G_missing == 1 & $G_new == 0
near $G_agree 0.8
cii proportions 20 16, wilson
near $G_agree_lb `=r(lb)'
cii proportions 20 16, exact
near $G_agree_ub_exact `=r(ub)'
datasignature
assert "`r(datasignature)'" == "`rerun'"

* ==============================================================================
* Test labels-3: level() changes the intervals and the exact bound
* Verifies each level against indep and that intervals nest by level.
* ==============================================================================
display as text "{hline 70}" _n "TEST labels-3: level()"
foreach L in 80 90 95 99 99.5 {
    driftcheck labels barrier using key_ref, id(id) minagree(0.5) level(`L')
    grab
    checkall barrier using key_ref, id(id) level(`L')
    local lb`=round(`L'*10)' = $G_agree_lb
    local ub`=round(`L'*10)' = $G_agree_ub
    local d`=round(`L'*10)' = $G_diff_ub
}
assert `lb800' > `lb900' & `lb900' > `lb950' & `lb950' > `lb990' & `lb990' > `lb995'
assert `ub800' < `ub900' & `ub900' < `ub950' & `ub950' < `ub990'
assert `d800' < `d900' & `d900' < `d950' & `d950' < `d990' & `d990' < `d995'
* the default is level(95), i.e. c(level)
driftcheck labels barrier using key_ref, id(id) minagree(0.5)
near r(agree_lb) `lb950'
* set level changes the default
set level 90
driftcheck labels barrier using key_ref, id(id) minagree(0.5)
near r(agree_lb) `lb900'
set level 95
* out-of-range levels are refused by cilevel
rcof `"driftcheck labels barrier using key_ref, id(id) minagree(0.5) level(5)"' == 198
rcof `"driftcheck labels barrier using key_ref, id(id) minagree(0.5) level(100)"' == 198

* ==============================================================================
* Test labels-4: minagree() at and around the boundary; its range checks
* Verifies agree == minagree passes, a hair above stops, 0 passes, range 198.
* ==============================================================================
display as text "{hline 70}" _n "TEST labels-4: minagree()"
driftcheck labels barrier using key_ref, id(id) minagree(0.8)
assert r(minagree) == 0.8 & reldif(r(agree), 0.8) < 1e-15
rcof `"driftcheck labels barrier using key_ref, id(id) minagree(0.80001)"' == 9
driftcheck labels barrier using key_ref, id(id) minagree(0)
assert r(minagree) == 0
driftcheck labels barrier using key_ref, id(id) minagree(.79999)
rcof `"driftcheck labels barrier using key_ref, id(id) minagree(-0.01)"' == 198
rcof `"driftcheck labels barrier using key_ref, id(id) minagree(1.01)"' == 198
rcof `"driftcheck labels barrier using key_ref, id(id) minagree(abc)"' == 198
* no minagree() and no replicate band: driftcheck asks for one, even with nostop
rcof `"driftcheck labels barrier using key_ref, id(id)"' == 198
rcof `"driftcheck labels barrier using key_ref, id(id) nostop"' == 198

* ==============================================================================
* Test labels-5: stop versus nostop
* Verifies stop gives r(9) and leaves data alone; nostop returns the results.
* ==============================================================================
display as text "{hline 70}" _n "TEST labels-5: nostop"
rcof `"driftcheck labels barrier using key_ref, id(id) minagree(0.9)"' == 9
datasignature
assert "`r(datasignature)'" == "`rerun'"
driftcheck labels barrier using key_ref, id(id) minagree(0.9) nostop
grab
checkall barrier using key_ref, id(id)
assert $G_minagree == 0.9 & $G_changed == 3
datasignature
assert "`r(datasignature)'" == "`rerun'"

* ==============================================================================
* Test labels-6: alpha() range checks
* Verifies alpha() must lie strictly between 0 and 0.5.
* ==============================================================================
display as text "{hline 70}" _n "TEST labels-6: alpha() range"
foreach a in 0 0.5 0.7 -0.1 {
    rcof `"driftcheck labels barrier using key_ref, id(id) minagree(0.5) alpha(`a')"' == 198
}
driftcheck labels barrier using key_ref, id(id) minagree(0.5) alpha(0.49)
assert r(same) == 16
driftcheck labels barrier using key_ref, id(id) minagree(0.5) alpha(1e-6)
assert r(same) == 16

* ==============================================================================
* Test labels-7: directional drift, p_sm against symmetry, alpha() sets the
* Stuart-Maxwell warning
* Verifies p_sm with indep, and that the warning shows only when p_sm < alpha.
* ==============================================================================
display as text "{hline 70}" _n "TEST labels-7: Stuart-Maxwell and alpha()"
clear
set obs 300
set seed 20261220
generate long rid = _n
generate byte code = 1 + mod(_n, 3)
label define c3 1 "low" 2 "mid" 3 "high"
label values code c3
driftcheck freeze using sm_ref, replace
* 9 rows move low -> mid, 2 move mid -> low: the changes lean one way
replace code = 2 if code == 1 & inrange(rid, 1, 27)
replace code = 1 if code == 2 & inrange(rid, 100, 105)
driftcheck labels code using sm_ref, id(rid) minagree(0.5)
grab
checkall code using sm_ref, id(rid)
local psm = $G_p_sm
assert `psm' > 0.0005 & `psm' < 0.3
local ahi = min(0.49, `psm' * 1.5)
local alo = `psm' / 1.5
capture log close lg
log using sm_hi.log, text replace name(lg)
driftcheck labels code using sm_ref, id(rid) minagree(0.5) alpha(`ahi')
log close lg
logcount sm_hi.log "lean one way"
assert r(n) == 1
log using sm_lo.log, text replace name(lg)
driftcheck labels code using sm_ref, id(rid) minagree(0.5) alpha(`alo')
log close lg
logcount sm_lo.log "lean one way"
assert r(n) == 0

* ==============================================================================
* Test labels-8: list() shows up to # changed rows, sorted by id, with value
* labels on a numeric id
* Verifies the default 10, list(2), list(0), and the labelled id text.
* ==============================================================================
display as text "{hline 70}" _n "TEST labels-8: list()"
import delimited using "$pkgroot/driftcheck_rerun.csv", clear varnames(1) stringcols(2)
log using l_def.log, text replace name(lg)
driftcheck labels barrier using key_ref, id(id) minagree(0.5)
log close lg
logcount l_def.log "  id " 1
assert r(n) == 3
logcount l_def.log "  id 11:  transport -> other" 1
assert r(n) == 1
logcount l_def.log "  id 15:  other -> none" 1
assert r(n) == 1
logcount l_def.log "First changed rows:"
assert r(n) == 1
log using l_2.log, text replace name(lg)
driftcheck labels barrier using key_ref, id(id) minagree(0.5) list(2)
log close lg
logcount l_2.log "  id " 1
assert r(n) == 2
logcount l_2.log "  id 20:" 1
assert r(n) == 0
log using l_0.log, text replace name(lg)
driftcheck labels barrier using key_ref, id(id) minagree(0.5) list(0)
log close lg
logcount l_0.log "  id " 1
assert r(n) == 0
logcount l_0.log "First changed rows:"
assert r(n) == 0
* the changed-pairs table is still shown with list(0)
logcount l_0.log "transport -> other"
assert r(n) == 1
* more than 10 changes: the default shows 10; list(25) shows all 12
clear
set obs 30
generate int rid = _n
label define rl 1 "alpha"
label define rl 2 "beta", add
label values rid rl
generate str5 ans = cond(mod(_n, 2), "yes", "no")
driftcheck freeze using lst_ref, replace
replace ans = cond(ans == "yes", "no", "yes") if rid <= 12
log using l_10.log, text replace name(lg)
driftcheck labels ans using lst_ref, id(rid) minagree(0.5)
log close lg
logcount l_10.log "  rid " 1
assert r(n) == 10
* the value label shows the id's text, not its code
logcount l_10.log "  rid alpha:  yes -> no" 1
assert r(n) == 1
logcount l_10.log "  rid beta:  no -> yes" 1
assert r(n) == 1
log using l_25.log, text replace name(lg)
driftcheck labels ans using lst_ref, id(rid) minagree(0.5) list(25)
log close lg
logcount l_25.log "  rid " 1
assert r(n) == 12
rcof `"driftcheck labels ans using lst_ref, id(rid) minagree(0.5) list(-1)"' == 198

* ==============================================================================
* Test labels-9: saving() writes one row per id with status same, changed,
* missing, or new row; replace; a path with a space; no replace refuses
* Verifies the saved file row by row against the reference and the data.
* ==============================================================================
display as text "{hline 70}" _n "TEST labels-9: saving()"
import delimited using "$pkgroot/driftcheck_rerun.csv", clear varnames(1) stringcols(2)
* drop id 3 (row in the reference only) and add id 21 (new row)
drop if id == 3
set obs `=_N + 1'
replace id = 21 in l
replace barrier = "none" in l
datasignature
local before "`r(datasignature)'"
driftcheck labels barrier using key_ref, id(id) minagree(0.5) saving("lab out", replace)
grab
checkall barrier using key_ref, id(id)
assert $G_N == 20 & $G_new == 1 & $G_missing == 2 & $G_same == 15 & $G_changed == 3
datasignature
assert "`r(datasignature)'" == "`before'"
confirm file "lab out.dta"
preserve
use "lab out", clear
assert _N == 21
confirm variable id barrier barrier_ref status
assert c(k) == 4
assert "`: variable label barrier_ref'" == "answer in the frozen reference"
assert "`: variable label barrier'" == "answer now"
isid id
assert inlist(status, "same", "changed", "missing", "new row")
assert status == "new row" if id == 21
assert barrier_ref == "" & barrier == "none" if id == 21
assert status == "missing" if inlist(id, 3, 16)
assert barrier == "" & barrier_ref == "schedule" if id == 3
assert status == "changed" if inlist(id, 11, 15, 20)
assert status == "same" if !inlist(id, 3, 11, 15, 16, 20, 21)
assert barrier == barrier_ref if status == "same"
count if status == "same"
assert r(N) == $G_same
count if status == "changed"
assert r(N) == $G_changed
count if status == "missing"
assert r(N) == $G_missing
count if status == "new row"
assert r(N) == $G_new
* the saved reference answers are those in key_ref
rename barrier now
merge 1:1 id using key_ref, keepusing(barrier) nogenerate
assert barrier == barrier_ref
restore
* without replace an existing file is refused, and memory is unchanged
rcof `"driftcheck labels barrier using key_ref, id(id) minagree(0.5) saving("lab out")"' == 602
datasignature
assert "`r(datasignature)'" == "`before'"
* saving() also writes when the run stops (nostop not given)
capture erase lab_stop.dta
rcof `"driftcheck labels barrier using key_ref, id(id) minagree(1) saving(lab_stop)"' == 9
confirm file lab_stop.dta

* ==============================================================================
* Test labels-10: allowunsigned; an edited frozen reference always stops
* Verifies r(9) without allowunsigned, equal results with it, and that an
* edited signed reference stops even with allowunsigned and nostop.
* ==============================================================================
display as text "{hline 70}" _n "TEST labels-10: allowunsigned"
import delimited using "$pkgroot/driftcheck_rerun.csv", clear varnames(1) stringcols(2)
rcof `"driftcheck labels barrier using key_plain, id(id) minagree(0.5)"' == 9
rcof `"driftcheck labels barrier using key_plain, id(id) minagree(0.5) nostop"' == 9
driftcheck labels barrier using key_plain, id(id) minagree(0.5) allowunsigned
grab
checkall barrier using key_plain, id(id)
assert $G_same == 16
* allowunsigned on a signed reference changes nothing
driftcheck labels barrier using key_ref, id(id) minagree(0.5) allowunsigned
assert r(same) == 16 & reldif(r(kappa), $G_kappa) < 1e-12
preserve
use key_ref, clear
replace barrier = "other" if id == 1
save key_edit, replace
restore
rcof `"driftcheck labels barrier using key_edit, id(id) minagree(0) nostop allowunsigned"' == 9

* ==============================================================================
* Test labels-11: numeric value-labelled codes with missing values, dropped
* and new rows (nlsw88 occupation)
* Verifies every r() result against indep.
* ==============================================================================
display as text "{hline 70}" _n "TEST labels-11: numeric labelled codes (nlsw88)"
sysuse nlsw88, clear
keep idcode occupation
count if missing(occupation)
assert r(N) > 0
driftcheck freeze using occ_ref, replace
set seed 12345
generate double u = runiform()
* drift: 6% move up one code, 2% become missing, 1% dropped, 15 new rows
replace occupation = min(occupation + 1, 13) if u < 0.06 & !missing(occupation)
replace occupation = . if inrange(u, 0.06, 0.08)
drop if inrange(u, 0.08, 0.09)
drop u
local n0 = _N
set obs `=`n0' + 15'
replace idcode = 90000 + _n if _n > `n0'
replace occupation = 3 if _n > `n0'
driftcheck labels occupation using occ_ref, id(idcode) minagree(0.5)
grab
checkall occupation using occ_ref, id(idcode)
assert $G_new == 15 & $G_changed > 0 & $G_missing > 0
* all upward moves: the changes lean one way
assert $G_p_sm < 0.05
* a numeric id that is a float
generate float fid = idcode
preserve
use occ_ref, clear
generate float fid = idcode
driftcheck freeze using occ_ref_f, replace
restore
driftcheck labels occupation using occ_ref_f, id(fid) minagree(0.5)
assert r(N) == $G_N & r(same) == $G_same

* ==============================================================================
* Test labels-12: two-variable id(): a string and a numeric id, rows in a
* different order now
* Verifies indep, that id(state) alone is not unique (459), and that a
* reference lacking an id variable gives r(111).
* ==============================================================================
display as text "{hline 70}" _n "TEST labels-12: multi-variable id()"
clear
set obs 40
generate str2 state = word("TX OK LA NM AR", 1 + mod(_n - 1, 5))
generate int year = 2000 + floor((_n - 1) / 5)
generate byte rating = 1 + mod(_n, 3)
label define rt 1 "poor" 2 "fair" 3 "good"
label values rating rt
driftcheck freeze using mv_ref, replace
replace rating = 1 if state == "TX" & year < 2004
replace rating = . if state == "LA" & year == 2007
gsort -year state
driftcheck labels rating using mv_ref, id(state year) minagree(0.5)
grab
checkall rating using mv_ref, id(state year)
assert $G_N == 40 & $G_missing == 1
rcof `"driftcheck labels rating using mv_ref, id(state) minagree(0.5)"' == 459
preserve
use mv_ref, clear
drop year
generate n = _n
save mv_noyear, replace
restore
rcof `"driftcheck labels rating using mv_noyear, id(state year) minagree(0.5) allowunsigned"' == 111
* id unique in memory but not in the reference
preserve
use mv_ref, clear
replace year = 2000 if year == 2001
save mv_dupref, replace
restore
rcof `"driftcheck labels rating using mv_dupref, id(state year) minagree(0.5) allowunsigned"' == 459

* ==============================================================================
* Test labels-13: missing answers, string and numeric
* Verifies blank and space-only strings count as missing, both-missing rows
* count as same, answered-now-but-missing-before counts as changed, and
* extended missing values (.a, .b) count as missing.
* ==============================================================================
display as text "{hline 70}" _n "TEST labels-13: missing answers"
clear
input str3 k str6 s byte n
"a" "x"   1
"b" "x"   1
"c" ""    .
"d" ""    .a
"e" "y"   2
"f" " "   .
"g" "y"   2
"h" "z"   3
end
driftcheck freeze using ms_ref, replace
* now: b loses its answer, c stays blank, d gains one, f stays blank, h blank
replace s = ""   if k == "b"
replace s = "x"  if k == "d"
replace s = "  " if k == "h"
replace n = .b   if k == "b"
replace n = 1    if k == "d"
replace n = .    if k == "h"
replace n = .b   if k == "c"
driftcheck labels s using ms_ref, id(k) minagree(0) list(0)
grab
checkall s using ms_ref, id(k)
* same: a c e f g; changed: d; missing: b h
assert $G_N == 8 & $G_same == 5 & $G_changed == 1 & $G_missing == 2
driftcheck labels n using ms_ref, id(k) minagree(0)
grab
checkall n using ms_ref, id(k)
assert $G_N == 8 & $G_same == 5 & $G_changed == 1 & $G_missing == 2
driftcheck labels s using ms_ref, id(k) minagree(0) saving(ms_out, replace)
preserve
use ms_out, clear
assert status == "same" if inlist(k, "a", "c", "e", "f", "g")
assert status == "changed" if k == "d"
assert status == "missing" if inlist(k, "b", "h")
restore
* every answer missing now
replace s = ""
driftcheck labels s using ms_ref, id(k) minagree(0)
grab
checkall s using ms_ref, id(k)
* same: c, d, f (blank both times); missing: the other 5
assert $G_changed == 0 & $G_same == 3 & $G_missing == 5
assert missing($G_kappa) & missing($G_ac1) & missing($G_p_sm)

* ==============================================================================
* Test labels-14: rows added and dropped since the freeze
* Verifies N counts reference rows only; new rows are not compared; dropped
* rows count as missing, even when their reference answer was blank.
* ==============================================================================
display as text "{hline 70}" _n "TEST labels-14: new and dropped rows"
use ms_ref, clear
drop if inlist(k, "a", "c")
set obs `=_N + 3'
replace k = "n" + string(_n) if k == ""
replace s = "x" if substr(k, 1, 1) == "n"
driftcheck labels s using ms_ref, id(k) minagree(0)
grab
checkall s using ms_ref, id(k)
assert $G_N == 8 & $G_new == 3 & $G_missing == 2 & $G_same == 6

* ==============================================================================
* Test labels-15: a single category
* Verifies agree = 1 with kappa, AC1, p_sm missing, then one change.
* ==============================================================================
display as text "{hline 70}" _n "TEST labels-15: single category"
clear
set obs 25
generate id = _n
generate str3 a = "yes"
driftcheck freeze using one_ref, replace
driftcheck labels a using one_ref, id(id) minagree(1)
grab
checkall a using one_ref, id(id)
assert $G_agree == 1 & missing($G_ac1) & missing($G_p_sm)
assert missing($G_kappa)
replace a = "no" in 7
driftcheck labels a using one_ref, id(id) minagree(0.9)
grab
checkall a using one_ref, id(id)
assert $G_changed == 1 & !missing($G_ac1)
* a single row in both files: kappa, AC1 and p_sm cannot be computed
keep in 1
driftcheck labels a using one_ref, id(id) minagree(0)
grab
assert $G_N == 25 & $G_same == 1 & $G_missing == 24
assert missing($G_kappa) & missing($G_ac1) & missing($G_p_sm)

* ==============================================================================
* Test labels-16: no answer agrees
* Verifies agree = 0, exact lower bound 0, diff_ub = 1, negative kappa by
* hand, minagree(0) passes and any positive minagree stops.
* ==============================================================================
display as text "{hline 70}" _n "TEST labels-16: none agree"
clear
set obs 30
generate id = _n
generate str1 a = cond(mod(_n, 2), "A", "B")
driftcheck freeze using none_ref, replace
replace a = cond(a == "A", "B", "A")
driftcheck labels a using none_ref, id(id) minagree(0)
grab
checkall a using none_ref, id(id)
assert $G_same == 0 & $G_agree == 0 & $G_agree_lb_exact == 0
near $G_diff_ub 1
assert $G_kappa < 0
rcof `"driftcheck labels a using none_ref, id(id) minagree(0.01)"' == 9
* level() at the edge of no agreement
driftcheck labels a using none_ref, id(id) minagree(0) level(99)
grab
checkall a using none_ref, id(id) level(99)

* ==============================================================================
* Test labels-17: sysuse auto, string id with spaces, numeric answer with
* missing values in both files
* Verifies every r() result against indep.
* ==============================================================================
display as text "{hline 70}" _n "TEST labels-17: auto, rep78 by make"
sysuse auto, clear
keep make rep78 foreign
driftcheck freeze using auto_ref, replace
replace rep78 = rep78 + 1 if foreign & rep78 < 5
replace rep78 = . in 1/3
replace rep78 = 3 if missing(rep78) & make == "Plym. Sapporo"
driftcheck labels rep78 using auto_ref, id(make) minagree(0.5) list(3)
grab
checkall rep78 using auto_ref, id(make)
assert $G_N == 74

* ==============================================================================
* Test labels-18: error paths
* Verifies the return codes for each error that labels checks.
* ==============================================================================
display as text "{hline 70}" _n "TEST labels-18: errors"
import delimited using "$pkgroot/driftcheck_rerun.csv", clear varnames(1) stringcols(2)
* id() is required
rcof `"driftcheck labels barrier using key_ref, minagree(1)"' == 198
* reference not found
rcof `"driftcheck labels barrier using no_such_ref, id(id) minagree(1)"' == 601
* id not unique in memory
preserve
expand 2 in 1
rcof `"driftcheck labels barrier using key_ref, id(id) minagree(1)"' == 459
restore
* string now, numeric in the reference
preserve
encode barrier, generate(b)
drop barrier
rename b barrier
rcof `"driftcheck labels barrier using key_ref, id(id) minagree(1)"' == 109
restore
* id types differ between the files (string now, numeric in the reference)
preserve
tostring id, replace
rcof `"driftcheck labels barrier using key_ref, id(id) minagree(1)"' == 106
restore
* prob() needs gold()
generate double pr = 0.5
rcof `"driftcheck labels barrier using key_ref, id(id) minagree(1) prob(pr)"' == 198
* the variable does not exist in memory
rcof `"driftcheck labels nosuch using key_ref, id(id) minagree(1)"' == 111
* unknown option
rcof `"driftcheck labels barrier using key_ref, id(id) minagree(1) bogus"' == 198

* ==============================================================================
* Test labels-19: names that are prefixes of other names
* Verifies driftcheck never abbreviates: a variable or id that exists in the
* reference only under a longer name gives r(111), even with varabbrev on,
* and a longer sibling variable is never used instead.
* ==============================================================================
display as text "{hline 70}" _n "TEST labels-19: varabbrev-sensitive names"
clear
set obs 12
generate idx = _n
generate str3 answer = cond(_n <= 6, "yes", "no")
generate str3 answer2 = "no"
driftcheck freeze using ab_ref, replace
* memory: ans and id; the reference has answer and idx only
generate str3 ans = answer
rcof `"driftcheck labels ans using ab_ref, id(idx) minagree(0)"' == 111
generate id = idx
rcof `"driftcheck labels answer using ab_ref, id(id) minagree(0)"' == 111
set varabbrev on
rcof `"driftcheck labels ans using ab_ref, id(idx) minagree(0)"' == 111
rcof `"driftcheck labels answer using ab_ref, id(id) minagree(0)"' == 111
set varabbrev off
* answer is compared with answer, not answer2
driftcheck labels answer using ab_ref, id(idx) minagree(1)
assert r(same) == 12
replace answer2 = "yes"
driftcheck labels answer using ab_ref, id(idx) minagree(1)
assert r(same) == 12
driftcheck labels answer2 using ab_ref, id(idx) minagree(0)
assert r(same) == 0 & r(changed) == 12

* ==============================================================================
* Test labels-20: freeze with answer() and replicates()
* Verifies band_p, band_min, band_max, band_R by hand (string and numeric,
* with answers missing on some rows), and the pairing and type errors.
* ==============================================================================
display as text "{hline 70}" _n "TEST labels-20: freezing the replicate band"
clear
set obs 40
generate rid = _n
generate str4 ans = word("aa bb cc dd", 1 + mod(_n, 4))
generate str4 rep1 = ans
replace rep1 = "zz" if rid <= 4
generate str4 rep2 = ans
replace rep2 = "zz" if inrange(rid, 11, 12)
generate str4 rep3 = ans
replace rep3 = "zz" if inrange(rid, 21, 26)
driftcheck freeze using band_ref, answer(ans) replicates(rep1 rep2 rep3) replace
assert r(band_R) == 3
near r(band_p) `=(36/40 + 38/40 + 34/40) / 3'
near r(band_min) `=34/40'
near r(band_max) `=38/40'
local p0 = (36/40 + 38/40 + 34/40) / 3
driftcheck describe using band_ref
* pairing and type errors
rcof `"driftcheck freeze using bx, replicates(rep1) replace"' == 198
rcof `"driftcheck freeze using bx, answer(ans) replace"' == 198
generate byte nrep = 1
rcof `"driftcheck freeze using bx, answer(ans) replicates(rep1 nrep) replace"' == 109
drop nrep
* numeric answers missing on 4 rows: those rows leave the denominator; a
* missing replicate answer on an answered row counts as a disagreement
preserve
generate byte nans = 1 + mod(_n, 3)
replace nans = . if rid > 36
generate byte r1 = nans
replace r1 = 9 if rid <= 3
generate byte r2 = nans
replace r2 = . if rid == 5
replace r2 = 9 if rid == 40
driftcheck freeze using band_num, answer(nans) replicates(r1 r2) replace
near r(band_p) `=(33/36 + 35/36) / 2'
near r(band_min) `=33/36'
near r(band_max) `=35/36'
restore

* ==============================================================================
* Test labels-21: the replicate-run test
* Verifies p_low = P(X <= same), p_high = P(X >= same) for X ~ Bin(N, band_p)
* with binomial(); the stop when p_low < alpha; nostop; a smaller alpha;
* too_high when p0 < 1 and p_high < alpha; no too_high when p0 = 1;
* r(minagree) missing; minagree() and the band together.
* ==============================================================================
display as text "{hline 70}" _n "TEST labels-21: replicate-run test"
use band_ref, clear
keep rid ans
* (a) identical answers: implausibly high agreement
driftcheck labels ans using band_ref, id(rid)
grab
checkall ans using band_ref, id(rid)
near $G_band_p `p0' 1e-12
near $G_p_low `=binomial(40, 40, `p0')'
near $G_p_high `=1 - binomial(40, 39, `p0')'
assert `p0'^40 < 0.05
assert $G_too_high == 1 & $G_warnings == 1 & missing($G_minagree)
* with a tiny alpha the high-agreement warning is not raised
driftcheck labels ans using band_ref, id(rid) alpha(0.001)
assert r(too_high) == (`p0'^40 < 0.001) & r(warnings) == r(too_high)
* (b) 31 of 40 agree: low agreement, p_low between 0.001 and 0.05
replace ans = "qq" if rid <= 9
local pl = binomial(40, 31, `p0')
assert `pl' > 0.001 & `pl' < 0.05
rcof `"driftcheck labels ans using band_ref, id(rid)"' == 9
driftcheck labels ans using band_ref, id(rid) nostop
grab
checkall ans using band_ref, id(rid)
near $G_p_low `pl'
near $G_p_high `=1 - binomial(40, 30, `p0')'
assert $G_too_high == 0
driftcheck labels ans using band_ref, id(rid) alpha(0.001)
near r(p_low) `pl'
* the band passes but minagree() stops; then both pass
rcof `"driftcheck labels ans using band_ref, id(rid) alpha(0.001) minagree(0.9)"' == 9
driftcheck labels ans using band_ref, id(rid) alpha(0.001) minagree(0.75)
assert r(minagree) == 0.75
* minagree passes but the band stops
rcof `"driftcheck labels ans using band_ref, id(rid) minagree(0.5)"' == 9
* (c) no answer agrees: P(X <= 0)
replace ans = "qq"
driftcheck labels ans using band_ref, id(rid) nostop
near r(p_low) `=binomial(40, 0, `p0')' 1e-6
near r(p_high) 1
* (d) a band with p0 = 1: identical answers are not "too high"; any change stops
clear
set obs 30
generate rid = _n
generate str2 ans = cond(_n <= 15, "y", "n")
generate str2 rep1 = ans
generate str2 rep2 = ans
driftcheck freeze using band1_ref, answer(ans) replicates(rep1 rep2) replace
assert r(band_p) == 1
keep rid ans
driftcheck labels ans using band1_ref, id(rid)
assert r(band_p) == 1 & r(too_high) == 0 & r(warnings) == 0
near r(p_low) 1
near r(p_high) 1
replace ans = "n" in 1
rcof `"driftcheck labels ans using band1_ref, id(rid)"' == 9
driftcheck labels ans using band1_ref, id(rid) nostop
near r(p_low) 0

* ==============================================================================
* Test labels-22: r(warnings) counts instrument-setting warnings with the
* high-agreement warning
* Verifies one llm() mismatch adds one warning, and with too_high two.
* ==============================================================================
display as text "{hline 70}" _n "TEST labels-22: warnings"
use band_ref, clear
driftcheck freeze using band_llm, answer(ans) replicates(rep1 rep2 rep3) llm(m-1) replace
keep rid ans
driftcheck labels ans using band_llm, id(rid) llm(m-1)
assert r(warnings) == 1 & r(too_high) == 1
driftcheck labels ans using band_llm, id(rid) llm(m-2)
assert r(warnings) == 2 & r(too_high) == 1
driftcheck labels ans using band_llm, id(rid) llm(m-2) minagree(0.5) alpha(0.001)
assert r(warnings) == 1 + (`p0'^40 < 0.001)

* ==============================================================================
* Test labels-23: level() values whose one-sided bound needs a level that is
* not a round number, and levels below 50 (cilevel allows 10 to 99.99)
* Verifies the run succeeds and every r() result matches indep; and that a
* run where no id matches the reference stops with r(2000).  (Kept last
* so that a failure here does not hide the results of the tests above.)
* ==============================================================================
display as text "{hline 70}" _n "TEST labels-23: level(99.9), level(99.99), level(40); no match"
import delimited using "$pkgroot/driftcheck_rerun.csv", clear varnames(1) stringcols(2)
foreach L in 99.9 99.99 40 {
    capture noisily driftcheck labels barrier using key_ref, id(id) minagree(0.5) level(`L')
    display as text "level(`L'): rc = " _rc
    local rc`=round(`L'*100)' = _rc
}
* no row of the reference matches a row in memory on id(): r(2000)
use ms_ref, clear
replace k = "z" + k
capture noisily driftcheck labels s using ms_ref, id(k) minagree(0)
local rcnomatch = _rc
* BUG: no-match check is dead code; N counts reference-only rows, so it never fires
assert `rcnomatch' == 2000
import delimited using "$pkgroot/driftcheck_rerun.csv", clear varnames(1) stringcols(2)
foreach L in 99.9 99.99 40 {
    * BUG: level() below 55, or like 99.9, makes the diff_ub bound call cii with a bad level
    assert `rc`=round(`L'*100)'' == 0
    driftcheck labels barrier using key_ref, id(id) minagree(0.5) level(`L')
    grab
    checkall barrier using key_ref, id(id) level(`L')
}

* ==============================================================================
* Test labels-24: the printed summary and decision messages
* Verifies the Wilson CI text against cii, the "cannot be ruled out" bound
* against 1 - (1-level/100)^(1/N) at two levels, the kappa and new-row lines,
* and the pass, stop, nostop, band-pass, band-stop and too-high messages.
* ==============================================================================
display as text "{hline 70}" _n "TEST labels-24: printed messages"
import delimited using "$pkgroot/driftcheck_rerun.csv", clear varnames(1) stringcols(2)
quietly cii proportions 20 16, wilson
local wl = strtrim(string(100*r(lb), "%5.1f"))
local wu = strtrim(string(100*r(ub), "%5.1f"))
capture log close lg
log using m_pass.log, text replace name(lg)
driftcheck labels barrier using key_ref, id(id) minagree(0.8)
log close lg
logcount m_pass.log "(80.0%; 95% CI `wl' to `wu'%, Wilson)"
assert r(n) == 1
logcount m_pass.log "Agreement 0.800 meets minagree(0.8)."
assert r(n) == 1
logcount m_pass.log "  kappa: " 1
assert r(n) == 1
* no new rows: no "new:" line; changes present: no "cannot be ruled out" line
logcount m_pass.log "  new: " 1
assert r(n) == 0
logcount m_pass.log "cannot be ruled out"
assert r(n) == 0
log using m_stop.log, text replace name(lg)
capture noisily driftcheck labels barrier using key_ref, id(id) minagree(0.9)
assert _rc == 9
driftcheck labels barrier using key_ref, id(id) minagree(0.9) nostop
log close lg
logcount m_stop.log "driftcheck stops: agreement 0.800 is below minagree(0.9)" 1
assert r(n) == 1
logcount m_stop.log "agreement 0.800 is below minagree(0.9); not stopping (nostop)" 1
assert r(n) == 1
* identical answers: the bound line, at level 95 and 99
import delimited using "$pkgroot/driftcheck_key.csv", clear varnames(1)
keep id barrier
local b95 = strtrim(string(100*(1 - 0.05^(1/20)), "%5.1f"))
local b99 = strtrim(string(100*(1 - 0.01^(1/20)), "%5.1f"))
log using m_bound.log, text replace name(lg)
driftcheck labels barrier using key_ref, id(id) minagree(1)
driftcheck labels barrier using key_ref, id(id) minagree(1) level(99)
log close lg
logcount m_bound.log "change rates up to `b95'% cannot be ruled out"
assert r(n) == 1
logcount m_bound.log "(one-sided 95% exact bound)."
assert r(n) == 1
logcount m_bound.log "change rates up to `b99'% cannot be ruled out"
assert r(n) == 1
logcount m_bound.log "(one-sided 99% exact bound)."
assert r(n) == 1
* a new row prints the new: line with its count
set obs 21
replace id = 99 in 21
replace barrier = "other" in 21
log using m_new.log, text replace name(lg)
driftcheck labels barrier using key_ref, id(id) minagree(1)
assert r(new) == 1
log close lg
logcount m_new.log "  new:          1  (rows not in the reference" 1
assert r(n) == 1
* band messages: within, too high, and the stop
use band_ref, clear
keep rid ans
log using m_band.log, text replace name(lg)
driftcheck labels ans using band_ref, id(rid)
replace ans = "qq" if rid <= 9
capture noisily driftcheck labels ans using band_ref, id(rid)
assert _rc == 9
driftcheck labels ans using band_ref, id(rid) alpha(0.001)
log close lg
logcount m_band.log "Against 3 replicate runs (mean agreement" 1
assert r(n) == 3
logcount m_band.log "came from a cache or a saved earlier run"
assert r(n) == 1
logcount m_band.log "driftcheck stops: agreement 0.775 is lower than the replicate runs make likely" 1
assert r(n) == 1
logcount m_band.log "Agreement 0.775 is within the replicate runs' variation." 1
assert r(n) == 1

* ==============================================================================
* Test labels-25: the changed-pairs table and the listed rows, checked against
* an independent merge: numeric codes, a two-variable id, a string id with
* spaces (auto make); sort order in memory is kept
* Verifies each "ref -> now" count and the first list() rows by sorted id.
* ==============================================================================
display as text "{hline 70}" _n "TEST labels-25: pairs table and list() rows"
capture program drop pairsok
program define pairsok
    * pairsok logfile var ref id listn: checks pair counts and first listn rows
    args logf v ref id listn
    preserve
    keep `id' `v'
    rename `v' now__
    quietly merge 1:1 `id' using `"`ref'"', keepusing(`v') nogenerate keep(match)
    quietly keep if !missing(now__) & !missing(`v') & now__ != `v'
    quietly generate str40 pr__ = string(`v') + " -> " + string(now__)
    quietly levelsof pr__, local(prs)
    foreach p of local prs {
        quietly count if pr__ == `"`p'"'
        local cn = string(r(N))
        local line = "  " + (5 - strlen("`cn'")) * " " + "`cn'" + "  `p'"
        logcount `logf' `"`line'"' 1
        if r(n) != 1 {
            display as error `"pairsok: no line `line'"'
            exit 9
        }
    }
    sort `id'
    local nl = min(`listn', _N)
    forvalues i = 1/`nl' {
        local t ""
        foreach w of local id {
            capture confirm string variable `w'
            if !_rc local t `"`t' `=`w'[`i']'"'
            else local t `"`t' `=strofreal(`w'[`i'], "%18.0g")'"'
        }
        local t = strtrim(`"`t'"')
        local line `"  `id' `t':  `=pr__[`i']'"'
        logcount `logf' `"`line'"' 1
        if r(n) != 1 {
            display as error `"pairsok: no line `line'"'
            exit 9
        }
    }
    logcount `logf' "  `id' " 1
    if r(n) != `nl' {
        display as error "pairsok: listed rows " r(n) ", expected `nl'"
        exit 9
    }
    restore
end
* numeric labelled codes: the table shows codes
use sm_ref, clear
replace code = 2 if code == 1 & inrange(rid, 1, 27)
replace code = 1 if code == 2 & inrange(rid, 100, 105)
log using p_sm.log, text replace name(lg)
driftcheck labels code using sm_ref, id(rid) minagree(0.5) list(4)
log close lg
logcount p_sm.log "      9  1 -> 2" 1
assert r(n) == 1
logcount p_sm.log "      2  2 -> 1" 1
assert r(n) == 1
pairsok p_sm.log code sm_ref rid 4
* two-variable id, rows sorted descending in memory; order kept afterwards
clear
set obs 40
generate str2 state = word("TX OK LA NM AR", 1 + mod(_n - 1, 5))
generate int year = 2000 + floor((_n - 1) / 5)
generate byte rating = 1 + mod(_n, 3)
driftcheck freeze using mv2_ref, replace
replace rating = 1 if state == "TX" & year < 2004
gsort -year -state
generate long ord = _n
log using p_mv.log, text replace name(lg)
driftcheck labels rating using mv2_ref, id(state year) minagree(0.5) saving(p_mv_out, replace)
log close lg
assert ord == _n
logcount p_mv.log "  state year TX 2000:  2 -> 1" 1
assert r(n) == 1
pairsok p_mv.log rating mv2_ref "state year" 10
* string id with spaces
sysuse auto, clear
keep make rep78 foreign
driftcheck freeze using auto2_ref, replace
replace rep78 = rep78 + 1 if foreign & rep78 < 5
log using p_auto.log, text replace name(lg)
driftcheck labels rep78 using auto2_ref, id(make) minagree(0.5) list(3)
log close lg
pairsok p_auto.log rep78 auto2_ref make 3

* ==============================================================================
* Test labels-26: instrument settings now against those stored at freeze
* Verifies each of fingerprint(), temperature(), seed(), prompt() (text and
* a file, hashed) adds one warning when it differs, none when it matches or
* is not given now, the warning text, and that warnings never stop the run.
* ==============================================================================
display as text "{hline 70}" _n "TEST labels-26: setting warnings"
tempname fh
file open `fh' using prompt1.txt, write text replace
file write `fh' "Code the main barrier."
file close `fh'
import delimited using "$pkgroot/driftcheck_key.csv", clear varnames(1)
keep id barrier
driftcheck freeze using meta_ref, llm(m-1) fingerprint(fp_a) temperature(0) ///
    seed(42) prompt(prompt1.txt) replace
driftcheck freeze using metat_ref, prompt("Code the barrier") replace
import delimited using "$pkgroot/driftcheck_rerun.csv", clear varnames(1) stringcols(2)
local base "driftcheck labels barrier using meta_ref, id(id) minagree(0.5)"
`base'
assert r(warnings) == 0
`base' llm(m-1) fingerprint(fp_a) temperature(0) seed(42) prompt(prompt1.txt)
assert r(warnings) == 0
`base' fingerprint(fp_b)
assert r(warnings) == 1
`base' temperature(0.7)
assert r(warnings) == 1
`base' seed(43)
assert r(warnings) == 1
log using w_all.log, text replace name(lg)
`base' llm(m-2) fingerprint(fp_b) temperature(1) seed(7) prompt(prompt1.txt)
assert r(warnings) == 4 & r(too_high) == 0 & r(same) == 16
log close lg
logcount w_all.log "  warning: fingerprint was fp_a at freeze and is fp_b now" 1
assert r(n) == 1
logcount w_all.log "  warning: seed was 42 at freeze and is 7 now" 1
assert r(n) == 1
logcount w_all.log "  warning: prompt hash was" 1
assert r(n) == 0
* the prompt file changes: its hash differs
file open `fh' using prompt1.txt, write text replace
file write `fh' "Code the main barrier!"
file close `fh'
log using w_pr.log, text replace name(lg)
`base' prompt(prompt1.txt)
assert r(warnings) == 1
log close lg
logcount w_pr.log "  warning: prompt hash was" 1
assert r(n) == 1
* the stored prompt hash is the SHA-256 of the original file bytes
preserve
use meta_ref, clear
local stored : char _dta[driftcheck_prompt]
restore
file open `fh' using prompt0.txt, write text replace
file write `fh' "Code the main barrier."
file close `fh'
python: import hashlib; from sfi import Macro; Macro.setLocal("h0", hashlib.sha256(open("prompt0.txt","rb").read()).hexdigest())
assert "`stored'" == "`h0'"
* a prompt given as text
driftcheck labels barrier using metat_ref, id(id) minagree(0.5) prompt("Code the barrier")
assert r(warnings) == 0
driftcheck labels barrier using metat_ref, id(id) minagree(0.5) prompt("Code the barrier.")
assert r(warnings) == 1
* warnings with a failing minagree still stop with r(9); warnings alone give rc 0
rcof `"driftcheck labels barrier using meta_ref, id(id) minagree(0.9) fingerprint(fp_b)"' == 9
capture `base' seed(1)
assert _rc == 0

* ==============================================================================
* Test labels-27: strL answers; codes compare exactly, so case matters
* Verifies every r() result against indep for strL, and "Yes" vs "yes" changed.
* ==============================================================================
display as text "{hline 70}" _n "TEST labels-27: strL and case"
clear
set obs 30
generate id = _n
generate strL a = word("yes no maybe", 1 + mod(_n, 3))
driftcheck freeze using strl_ref, replace
replace a = "no" in 1/4
replace a = "" in 5
replace a = "Yes" if a == "yes" & id > 20
driftcheck labels a using strl_ref, id(id) minagree(0)
grab
checkall a using strl_ref, id(id)
count if a == "Yes"
local nY = r(N)
assert `nY' > 0
driftcheck labels a using strl_ref, id(id) minagree(0) saving(strl_out, replace)
preserve
use strl_out, clear
assert status == "changed" if a == "Yes"
assert a_ref == "yes" if a == "Yes"
assert status == "missing" if id == 5
count if status == "changed" & a == "Yes"
assert r(N) == `nY'
restore
assert $G_missing == 1

* ==============================================================================
* Test labels-28: using paths: a folder and file name with spaces, an
* explicit .dta suffix, and no suffix all give the same results
* Verifies identical r() results across the three forms.
* ==============================================================================
display as text "{hline 70}" _n "TEST labels-28: using paths"
capture mkdir "sub dir"
copy key_ref.dta "sub dir/key ref.dta", replace
import delimited using "$pkgroot/driftcheck_rerun.csv", clear varnames(1) stringcols(2)
driftcheck labels barrier using key_ref, id(id) minagree(0.5)
grab
driftcheck labels barrier using key_ref.dta, id(id) minagree(0.5)
assert r(same) == $G_same & r(N) == $G_N & reldif(r(kappa), $G_kappa) < 1e-12
driftcheck labels barrier using "sub dir/key ref", id(id) minagree(0.5)
assert r(same) == $G_same & r(N) == $G_N & reldif(r(ac1), $G_ac1) < 1e-12
driftcheck labels barrier using "sub dir/key ref.dta", id(id) minagree(0.5)
assert r(same) == $G_same & r(changed) == $G_changed
rcof `"driftcheck labels barrier using "sub dir/no ref", id(id) minagree(0.5)"' == 601

* ==============================================================================
* Test labels-29: which check comes first, and memory left as it was
* Verifies a reference without the answer variable gives r(111) even when
* unsigned; an unsigned reference without minagree() gives r(9) before the
* r(198) for a missing minagree(); data and sort order unchanged after each.
* ==============================================================================
display as text "{hline 70}" _n "TEST labels-29: check order, memory kept"
preserve
use key_ref, clear
rename barrier barrier_old
save key_nobar, replace
restore
import delimited using "$pkgroot/driftcheck_rerun.csv", clear varnames(1) stringcols(2)
gsort -barrier id
generate long ord = _n
datasignature
local sig0 "`r(datasignature)'"
rcof `"driftcheck labels barrier using key_nobar, id(id) minagree(0.5)"' == 111
assert ord == _n
rcof `"driftcheck labels barrier using key_plain, id(id)"' == 9
assert ord == _n
rcof `"driftcheck labels barrier using key_plain, id(id) allowunsigned"' == 198
assert ord == _n
rcof `"driftcheck labels barrier using key_ref, id(id) minagree(1)"' == 9
assert ord == _n
driftcheck labels barrier using key_ref, id(id) minagree(0.5) list(5) saving(ord_out, replace)
assert ord == _n
datasignature
assert "`r(datasignature)'" == "`sig0'"

* ==============================================================================
* Test labels-30: saving() with numeric value-labelled codes
* Verifies the saved code_ref values equal the reference, status by hand,
* numeric types kept, and the value label still attached to the answer now.
* ==============================================================================
display as text "{hline 70}" _n "TEST labels-30: saving() with numeric codes"
use sm_ref, clear
replace code = 3 if rid == 1
replace code = . if rid == 2
drop if rid == 4
set obs `=_N + 1'
replace rid = 999 in l
replace code = 1 in l
driftcheck labels code using sm_ref, id(rid) minagree(0.5) saving(sm_out, replace)
grab
use sm_out, clear
assert _N == 301
confirm numeric variable code code_ref
assert "`: value label code'" == "c3"
preserve
use sm_ref, clear
rename code refcode
tempfile rc
save `rc'
restore
merge 1:1 rid using `rc', nogenerate
assert code_ref == refcode if rid != 999
assert status == "new row" if rid == 999
assert status == "missing" if inlist(rid, 2, 4)
assert status == "changed" if rid == 1
assert status == "same" if !inlist(rid, 1, 2, 4, 999)
count if status == "same"
assert r(N) == $G_same

* ==============================================================================
* Test labels-31: the replicate-run test at every count of agreements
* With N = 8 and a band of 0.75, for same = 0..8: p_low = P(X <= same),
* p_high = P(X >= same) by binomial(); stop iff p_low < alpha; too_high iff
* p_high < alpha (alpha 0.11, so all-agree is too high: 0.75^8 = 0.100).
* ==============================================================================
display as text "{hline 70}" _n "TEST labels-31: band at every count"
clear
set obs 8
generate rid = _n
generate str2 ans = word("a b c d", 1 + mod(_n, 4))
generate str2 r1 = ans
replace r1 = "x" if rid <= 2
generate str2 r2 = ans
replace r2 = "x" if inlist(rid, 3, 4)
driftcheck freeze using bsm_ref, answer(ans) replicates(r1 r2) replace
assert r(band_p) == 0.75 & r(band_min) == 0.75 & r(band_max) == 0.75 & r(band_R) == 2
local nstop 0
forvalues k = 0/8 {
    use bsm_ref, clear
    keep rid ans
    replace ans = "qq" if rid <= 8 - `k'
    driftcheck labels ans using bsm_ref, id(rid) alpha(0.11) nostop
    assert r(same) == `k' & r(N) == 8
    local pl = binomial(8, `k', 0.75)
    local ph = cond(`k' == 0, 1, 1 - binomial(8, `k' - 1, 0.75))
    near r(p_low) `pl' 1e-8
    near r(p_high) `ph' 1e-8
    assert r(band_p) == 0.75
    assert r(too_high) == (`ph' < 0.11)
    assert r(warnings) == r(too_high)
    capture driftcheck labels ans using bsm_ref, id(rid) alpha(0.11)
    assert _rc == cond(`pl' < 0.11, 9, 0)
    local nstop = `nstop' + (_rc == 9)
}
* P(X <= 4) = 0.114 > 0.11 and P(X <= 3) = 0.027: k = 0..3 stop
assert `nstop' == 4
* missing answers now count against the band (N stays 8)
use bsm_ref, clear
keep rid ans
replace ans = "" in 1/3
driftcheck labels ans using bsm_ref, id(rid) alpha(0.11) nostop
assert r(missing) == 3 & r(same) == 5 & r(N) == 8
near r(p_low) `=binomial(8, 5, 0.75)' 1e-8

* ==============================================================================
* Test labels-32: code 0 is an answer, not a missing value; agreement exactly
* at minagree()
* Verifies 0 -> 0 same, . -> 0 changed, 0 -> . missing, agree = 7/10 meets
* minagree(0.7), stops at minagree(0.7000001), against indep.
* ==============================================================================
display as text "{hline 70}" _n "TEST labels-32: zero codes, exact boundary"
clear
set obs 10
generate id = _n
generate byte z = mod(_n, 2)
replace z = . if id == 9
replace z = 0 if id == 10
driftcheck freeze using z_ref, replace
replace z = 1 - z if id == 8
replace z = 0 if id == 9
replace z = . if id == 10
driftcheck labels z using z_ref, id(id) minagree(0.7)
grab
checkall z using z_ref, id(id)
assert $G_same == 7 & $G_changed == 2 & $G_missing == 1 & $G_N == 10
assert $G_agree == 0.7 & $G_minagree == 0.7
rcof `"driftcheck labels z using z_ref, id(id) minagree(0.7000001)"' == 9
driftcheck labels z using z_ref, id(id) minagree(0.6999999)
assert r(same) == 7
* ==============================================================================
* Test labels-33: saving() with an answer variable whose name is 29 to 32
* characters long (a valid Stata name)
* Verifies the run succeeds and writes the file with status and the
* reference answers.  (Kept last: see the BUG note.)
* ==============================================================================
display as text "{hline 70}" _n "TEST labels-33: saving() with a long variable name"
clear
set obs 6
generate id = _n
generate str3 answer_with_a_very_long_name_xx = cond(_n < 4, "yes", "no")
assert strlen("answer_with_a_very_long_name_xx") == 31
driftcheck freeze using ln_ref, replace
replace answer_with_a_very_long_name_xx = "no" in 1
capture erase ln_out.dta
capture noisily driftcheck labels answer_with_a_very_long_name_xx using ln_ref, ///
    id(id) minagree(0) saving(ln_out, replace)
* BUG: saving() renames the reference answers to <var>_ref, which is not a valid name past 28 characters
assert _rc == 0
confirm file ln_out.dta
use ln_out, clear
assert _N == 6
assert status == "changed" if id == 1
assert status == "same" if id > 1

display as result "BATTERY labels PASSED"
