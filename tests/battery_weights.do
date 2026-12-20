* ==============================================================================
* battery_weights.do: test battery for driftcheck weights (freeze and compare)
* Tests every option of driftcheck weights: if/in, margins(), tolerance(),
* essdrop(), maxratio(), note(), replace, nostop, allowunsigned, log(), and
* the error paths.  Returned results are checked against independent
* calculations (aweighted means, Kish ESS by hand in Mata, SHA-256 in Python).
* Run from any scratch directory:
*   stata-mp -b do battery_weights.do "<package folder>"
* Judge by the log: it ends with "BATTERY weights PASSED", and it has no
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
global dcw "`tf'_weights"
mkdir "$dcw"
cd "$dcw"

* --- helpers -------------------------------------------------------------------
* Kish effective sample size by hand, in Mata, over the rows where touse != 0
capture program drop _t_ess
program define _t_ess, rclass
    args w touse
    mata: _tw = st_data(., "`w'", "`touse'")
    mata: st_numscalar("r(ess)", sum(_tw)^2 / sum(_tw:^2))
    mata: st_numscalar("r(n)", rows(_tw))
    mata: st_numscalar("r(sumw)", sum(_tw))
    mata: st_numscalar("r(maxw)", max(_tw))
    mata: st_numscalar("r(cv)", sqrt(variance(_tw)) / mean(_tw))
    mata: mata drop _tw
    return scalar ess = r(ess)
    return scalar n = r(n)
    return scalar sumw = r(sumw)
    return scalar maxw = r(maxw)
    return scalar cv = r(cv)
end

* weighted share of level l of margin m, independently: the aweighted mean of
* an indicator; rows with a missing m count in the denominator (as frozen)
capture program drop _t_share
program define _t_share, rclass
    args w m l touse
    tempvar d
    quietly generate byte `d' = (`m' == `l')
    quietly summarize `d' [aw=`w'] if `touse'
    return scalar share = r(mean)
end

* one value from a frozen reference: share where margin == m & level == l
capture program drop _t_ref
program define _t_ref, rclass
    args file m l
    preserve
    quietly use `"`file'"', clear
    quietly count if margin == "`m'" & abs(level - (`l')) < 1e-9
    return scalar N = r(N)
    quietly summarize share if margin == "`m'" & abs(level - (`l')) < 1e-9, meanonly
    return scalar share = r(mean)
    quietly count
    return scalar rows = r(N)
    quietly count if margin == "_summary"
    return scalar nsum = r(N)
    restore
end

* count the result lines of a text log that match a regular expression;
* command lines (". ...") and continuation lines ("> ...") are skipped
capture program drop _t_grep
program define _t_grep, rclass
    args file re
    tempname fh
    local n 0
    file open `fh' using `"`file'"', read text
    file read `fh' line
    while r(eof) == 0 {
        local c2 = substr(`"`macval(line)'"', 1, 2)
        if `"`c2'"' != ". " & `"`c2'"' != "> " {
            if ustrregexm(`"`macval(line)'"', `"`re'"') local ++n
        }
        file read `fh' line
    }
    file close `fh'
    return scalar n = `n'
end

* Frozen shares and summaries are stored as float in 0.2.0 (see Test
* weights-36), so values read back from a reference are compared at 1e-6;
* results computed live (r(ess)) are compared at 1e-12.

* the weights used for most tests: nlsw88 with unequal weights
capture program drop _t_data
program define _t_data
    sysuse nlsw88, clear
    generate double w = 1 + mod(idcode, 5) / 2
    generate byte one = 1
end

* ==============================================================================
* Test weights-1: freeze writes a signed reference and returns only r(ess)
* verified: r(ess) equals Kish (sum w)^2/sum w^2 computed in Mata; 5 summary rows
* ==============================================================================
display as text "{hline 70}"
display as text "TEST weights-1: freeze, Kish ESS by hand"
_t_data
_t_ess w one
local ess_hand = r(ess)
local n_hand = r(n)
local sumw_hand = r(sumw)
local maxw_hand = r(maxw)
local cv_hand = r(cv)
driftcheck weights freeze w using wref, margins(race married) note(raked to race and married)
assert reldif(r(ess), `ess_hand') < 1e-12
assert r(ess_ref) == .
assert r(margins_differ) == .
* the data in memory are left as they were
assert _N == 2246
confirm variable w one race married
confirm file wref.dta
_t_ref wref.dta race 1
* 3 race levels + 2 married levels + 6 summary rows (n, sum, ESS, max, CV, p99)
assert r(rows) == 11
assert r(nsum) == 6

* ==============================================================================
* Test weights-2: frozen weighted shares equal aweighted indicator means
* verified: every race (value-labeled codes 1-3) and married share, and levels
* stored as the numeric codes, not the label text
* ==============================================================================
display as text "{hline 70}"
display as text "TEST weights-2: frozen margin shares"
_t_data
foreach m in race married {
    quietly levelsof `m', local(levs)
    local tot 0
    foreach l of local levs {
        _t_share w `m' `l' one
        local s = r(share)
        _t_ref wref.dta `m' `l'
        assert r(N) == 1
        assert reldif(r(share), `s') < 1e-6
        local tot = `tot' + r(share)
    }
    assert reldif(`tot', 1) < 1e-6
}
preserve
use wref, clear
assert inlist(level, 1, 2, 3) if margin == "race"
assert inlist(level, 0, 1) if margin == "married"
restore

* ==============================================================================
* Test weights-3: the _summary rows hold n, sum, ESS, largest weight, and CV
* verified: levels 1-5 against Mata sums, max, and sd/mean
* ==============================================================================
display as text "{hline 70}"
display as text "TEST weights-3: summary rows"
preserve
use wref, clear
quietly summarize share if margin == "_summary" & level == 1, meanonly
assert r(mean) == `n_hand'
quietly summarize share if margin == "_summary" & level == 2, meanonly
assert reldif(r(mean), `sumw_hand') < 1e-6
quietly summarize share if margin == "_summary" & level == 3, meanonly
assert reldif(r(mean), `ess_hand') < 1e-6
quietly summarize share if margin == "_summary" & level == 4, meanonly
assert r(mean) == `maxw_hand'
quietly summarize share if margin == "_summary" & level == 5, meanonly
assert reldif(r(mean), `cv_hand') < 1e-6
restore

* ==============================================================================
* Test weights-4: note(), the weight name, and the data signature are stored
* verified: chars driftcheck_note/driftcheck_weights, datasignature confirm
* ==============================================================================
display as text "{hline 70}"
display as text "TEST weights-4: note, weight name, signature"
preserve
use wref, clear
local nt : char _dta[driftcheck_note]
assert `"`nt'"' == "raked to race and married"
local wn : char _dta[driftcheck_weights]
assert "`wn'" == "w"
local fr : char _dta[driftcheck_frozen]
assert "`fr'" != ""
datasignature confirm
restore

* ==============================================================================
* Test weights-5: compare unchanged weights passes with all results right
* verified: rc 0, margins_differ 0, warnings 0, ess == ess_ref == hand value
* ==============================================================================
display as text "{hline 70}"
display as text "TEST weights-5: compare, nothing changed"
_t_data
driftcheck weights w using wref, margins(race married)
assert r(margins_differ) == 0
assert r(warnings) == 0
assert reldif(r(ess), `ess_hand') < 1e-12
assert reldif(r(ess_ref), `ess_hand') < 1e-6
* the data in memory are untouched by compare
assert _N == 2246
confirm variable w one

* ==============================================================================
* Test weights-6: replace is required to overwrite a reference
* verified: r(602) without replace, file unchanged; with replace, new contents
* ==============================================================================
display as text "{hline 70}"
display as text "TEST weights-6: replace"
_t_data
capture driftcheck weights freeze w using wref, margins(race)
assert _rc == 602
_t_ref wref.dta married 1
assert r(N) == 1
driftcheck weights freeze w using wref2, margins(race)
capture driftcheck weights freeze w using wref2, margins(race married)
assert _rc == 602
driftcheck weights freeze w using wref2, margins(race married) replace
_t_ref wref2.dta married 1
assert r(N) == 1
* .dta is added when the name has no suffix, and an explicit suffix works too
driftcheck weights freeze w using wref3.dta
confirm file wref3.dta

* ==============================================================================
* Test weights-7: rescaled weights: shares and ESS do not move; maxratio()
* verified: x2 (largest weight exactly 2 times) gives no warning (strict >);
* x2.5 warns once; maxratio(3) silences it; ESS unchanged by hand
* ==============================================================================
display as text "{hline 70}"
display as text "TEST weights-7: rescaled weights"
_t_data
replace w = 2 * w
driftcheck weights w using wref, margins(race married)
assert r(margins_differ) == 0
assert r(warnings) == 0
assert reldif(r(ess), `ess_hand') < 1e-12
_t_data
replace w = 2.5 * w
driftcheck weights w using wref, margins(race married)
assert r(margins_differ) == 0
assert r(warnings) == 1
driftcheck weights w using wref, margins(race married) maxratio(3)
assert r(warnings) == 0
driftcheck weights w using wref, margins(race married) maxratio(2.4)
assert r(warnings) == 1

* ==============================================================================
* Test weights-8: changed margins stop (r(9)); nostop reports the same count
* verified: margins_differ equals the count of shares that moved, computed
* independently with aweighted means against the frozen shares
* ==============================================================================
display as text "{hline 70}"
display as text "TEST weights-8: changed margins, stop and nostop"
_t_data
replace w = 3 * w if race == 2
local expect 0
foreach m in race married {
    quietly levelsof `m', local(levs)
    foreach l of local levs {
        _t_share w `m' `l' one
        local s = r(share)
        _t_ref wref.dta `m' `l'
        if abs(`s' - r(share)) > 1e-6 local ++expect
    }
}
assert `expect' == 5
capture driftcheck weights w using wref, margins(race married)
assert _rc == 9
capture noisily driftcheck weights w using wref, margins(race married) nostop
assert _rc == 0
assert r(margins_differ) == `expect'
* checking only one margin counts the other margin's frozen rows as unmatched
driftcheck weights w using wref, margins(race) nostop
assert r(margins_differ) == 5
* a tolerance wider than any move passes every share
driftcheck weights w using wref, margins(race married) tolerance(0.5)
assert r(margins_differ) == 0

* ==============================================================================
* Test weights-9: compare without margins() against a reference with margins
* verified: every frozen margin row is unmatched (5), so it stops unless nostop
* ==============================================================================
display as text "{hline 70}"
display as text "TEST weights-9: compare without margins()"
_t_data
capture driftcheck weights w using wref
assert _rc == 9
driftcheck weights w using wref, nostop
assert r(margins_differ) == 5
assert r(warnings) == 0

* ==============================================================================
* Test weights-10: one extreme weight: ESS falls and the largest weight jumps
* verified: ESS by hand; warnings equal the independent count of the two rules
* ==============================================================================
display as text "{hline 70}"
display as text "TEST weights-10: one extreme weight"
_t_data
driftcheck weights freeze w using wnom
_t_data
replace w = 300 in 1
_t_ess w one
local ess1 = r(ess)
local essrel = (`ess1' / 2246) / (`ess_hand' / 2246)
assert 1 - `essrel' > 0.10
assert 300 > 2 * `maxw_hand'
driftcheck weights w using wnom
assert r(margins_differ) == 0
assert reldif(r(ess), `ess1') < 1e-12
assert reldif(r(ess_ref), `ess_hand') < 1e-6
assert r(warnings) == 2
* essdrop() high enough silences the ESS warning; maxratio() the other
driftcheck weights w using wnom, essdrop(`=1 - `essrel' + 0.01')
assert r(warnings) == 1
driftcheck weights w using wnom, essdrop(0.99) maxratio(1000)
assert r(warnings) == 0

* ==============================================================================
* Test weights-11: essdrop() and maxratio() thresholds on simulated weights
* verified: n=100, frozen w=1 (ESS 100); one weight 3 gives ESS 102^2/108
* ==============================================================================
display as text "{hline 70}"
display as text "TEST weights-11: essdrop and maxratio thresholds"
clear
set obs 100
generate double wt = 1
generate byte g = mod(_n, 2)
driftcheck weights freeze wt using sim, margins(g)
assert r(ess) == 100
replace wt = 3 in 1
local e = 102^2 / 108
local drop = 1 - (`e' / 100) / 1
driftcheck weights wt using sim, margins(g) nostop
assert reldif(r(ess), `e') < 1e-12
assert r(ess_ref) == 100
* the share of g moved (obs 1 has g == 1), so the margins differ
assert r(margins_differ) == 2
* default essdrop 0.10 > drop 0.0367: only the maxratio warning
assert `drop' > 0.036 & `drop' < 0.037
assert r(warnings) == 1
driftcheck weights wt using sim, margins(g) nostop essdrop(0.03)
assert r(warnings) == 2
driftcheck weights wt using sim, margins(g) nostop essdrop(0.03) maxratio(3)
assert r(warnings) == 1
driftcheck weights wt using sim, margins(g) nostop essdrop(0.04) maxratio(3)
assert r(warnings) == 0
* a weight exactly maxratio() times the frozen maximum does not warn (strict >)
driftcheck weights wt using sim, margins(g) nostop essdrop(0.04) maxratio(3)
assert r(warnings) == 0
driftcheck weights wt using sim, margins(g) nostop essdrop(0.04) maxratio(2.999999)
assert r(warnings) == 1

* ==============================================================================
* Test weights-12: tolerance(), including shares near zero and the boundary
* verified: default 1e-6 passes a 1e-9 rescale of one group, stops a 1e-4 one;
* tolerance(1e-3) passes it; a zero share that becomes tiny passes
* ==============================================================================
display as text "{hline 70}"
display as text "TEST weights-12: tolerance"
clear
set obs 200
generate double w = 1 + mod(_n, 3)
generate byte g = mod(_n, 2)
generate byte z = cond(_n <= 10, 2, mod(_n, 2))
replace w = 0 if z == 2
driftcheck weights freeze w using tol, margins(g z)
_t_ref tol.dta z 2
assert r(share) == 0
replace w = w * (1 + 1e-9) if g == 1
driftcheck weights w using tol, margins(g z)
assert r(margins_differ) == 0
replace w = w * (1 + 1e-4) if g == 1
* the change in the g share, independently
generate byte one = 1
_t_share w g 1 one
local s1 = r(share)
_t_ref tol.dta g 1
local d = abs(`s1' - r(share))
assert `d' > 1e-6 & `d' < 1e-3
capture driftcheck weights w using tol, margins(g z)
assert _rc == 9
driftcheck weights w using tol, margins(g z) tolerance(1e-3)
assert r(margins_differ) == 0
* tolerance set just below and just above the actual change in the g shares;
* z == 1 carries exactly the g == 1 weight (z == 2 rows weigh 0), so 4 rows move
driftcheck weights w using tol, margins(g z) tolerance(`=`d' * 0.9') nostop
assert r(margins_differ) == 4
driftcheck weights w using tol, margins(g z) tolerance(`=`d' * 1.1')
assert r(margins_differ) == 0
* a zero-weight category that picks up a tiny weight stays within tolerance
replace w = 1e-9 in 1
driftcheck weights w using tol, margins(z) tolerance(1e-3) nostop
* g rows are unmatched (not requested), z rows within tolerance
assert r(margins_differ) == 2
* a large weight on that category moves all three z shares
replace w = 50 in 1
driftcheck weights w using tol, margins(z) tolerance(1e-3) nostop
assert r(margins_differ) == 5

* ==============================================================================
* Test weights-13: if and in restrict the sample for freeze and compare
* verified: n and ESS on the subset by hand; same if passes; no if stops
* ==============================================================================
display as text "{hline 70}"
display as text "TEST weights-13: if and in"
_t_data
generate byte sub = race == 1
_t_ess w sub
local ess_sub = r(ess)
local n_sub = r(n)
driftcheck weights freeze w if race == 1 using wsub, margins(married)
assert reldif(r(ess), `ess_sub') < 1e-12
_t_ref wsub.dta _summary 1
assert r(share) == `n_sub'
_t_share w married 1 sub
local s = r(share)
_t_ref wsub.dta married 1
assert reldif(r(share), `s') < 1e-6
* only one race level in the subset: race is not a margin, so no race rows
driftcheck weights w if race == 1 using wsub, margins(married)
assert r(margins_differ) == 0
assert reldif(r(ess_ref), `ess_sub') < 1e-6
capture driftcheck weights w using wsub, margins(married)
assert _rc == 9
* in
generate byte first = _n <= 500
_t_ess w first
local ess_in = r(ess)
driftcheck weights freeze w in 1/500 using win
assert reldif(r(ess), `ess_in') < 1e-12
_t_ref win.dta _summary 1
assert r(share) == 500
driftcheck weights w in 1/500 using win
assert reldif(r(ess_ref), `ess_in') < 1e-6
assert r(warnings) == 0

* ==============================================================================
* Test weights-14: a margin variable with missing values, and missing weights
* verified: union shares use all rows (missing union included) in the
* denominator; missing weights are left out of n and of every sum
* ==============================================================================
display as text "{hline 70}"
display as text "TEST weights-14: missing values"
_t_data
quietly count if missing(union)
assert r(N) > 0
driftcheck weights freeze w using wun, margins(union)
_t_ref wun.dta union .
assert r(N) == 0
foreach l in 0 1 {
    _t_share w union `l' one
    local s = r(share)
    _t_ref wun.dta union `l'
    assert reldif(r(share), `s') < 1e-6
}
* missing weights
replace w = . in 1/7
generate byte nm = !missing(w)
_t_ess w nm
local ess_nm = r(ess)
driftcheck weights freeze w using wmiss, margins(race)
assert reldif(r(ess), `ess_nm') < 1e-12
_t_ref wmiss.dta _summary 1
assert r(share) == 2246 - 7
_t_share w race 2 nm
local s = r(share)
_t_ref wmiss.dta race 2
assert reldif(r(share), `s') < 1e-6

* ==============================================================================
* Test weights-15: a single category, categories added, and categories dropped
* verified: a constant margin has share 1; a new level and a lost level each
* count as differing (unmatched rows)
* ==============================================================================
display as text "{hline 70}"
display as text "TEST weights-15: single category, levels added and dropped"
_t_data
driftcheck weights freeze w using wone, margins(one race)
_t_ref wone.dta one 1
assert r(N) == 1
assert reldif(r(share), 1) < 1e-6
driftcheck weights w using wone, margins(one race)
assert r(margins_differ) == 0
* a new level of one appears: the share of 1 falls and level 2 is new
replace one = 2 in 1
driftcheck weights w using wone, margins(one race) nostop
assert r(margins_differ) == 2
* the "other" race level (3) disappears from the sample
_t_data
driftcheck weights w if race != 3 using wone, margins(one race) nostop
* race 1, 2 shares rise and race 3 is unmatched; one stays at share 1
assert r(margins_differ) == 3

* ==============================================================================
* Test weights-16: all-equal weights; no margin moves when the data are copies
* verified: ESS == n exactly when every weight is equal
* ==============================================================================
display as text "{hline 70}"
display as text "TEST weights-16: equal weights"
sysuse auto, clear
generate double w = 7
driftcheck weights freeze w using wauto, margins(foreign rep78)
assert reldif(r(ess), 74) < 1e-12
_t_ref wauto.dta foreign 1
local sf = r(share)
quietly count if foreign == 1
assert reldif(`sf', r(N) / 74) < 1e-6
* rep78 has 5 missing: its levels sum to 69/74
preserve
use wauto, clear
quietly summarize share if margin == "rep78"
assert reldif(r(sum), 69/74) < 1e-6
restore
driftcheck weights w using wauto, margins(foreign rep78)
assert r(margins_differ) == 0
assert r(warnings) == 0

* ==============================================================================
* Test weights-17: allowunsigned and an edited reference
* verified: an unsigned reference stops (r(9)) unless allowunsigned; an edited
* signed reference stops even with allowunsigned and nostop
* ==============================================================================
display as text "{hline 70}"
display as text "TEST weights-17: allowunsigned, edited reference"
preserve
use wauto, clear
char _dta[datasignature_si]
save wauto_unsigned, replace
use wauto, clear
replace share = share + 1 if margin == "_summary" & level == 2
save wauto_edited, replace
restore
capture driftcheck weights w using wauto_unsigned, margins(foreign rep78)
assert _rc == 9
capture driftcheck weights w using wauto_unsigned, margins(foreign rep78) nostop
assert _rc == 9
driftcheck weights w using wauto_unsigned, margins(foreign rep78) allowunsigned
assert r(margins_differ) == 0
capture driftcheck weights w using wauto_edited, margins(foreign rep78)
assert _rc == 9
capture driftcheck weights w using wauto_edited, margins(foreign rep78) allowunsigned nostop
assert _rc == 9
* the data in memory survive a refused check
assert _N == 74
confirm variable w

* ==============================================================================
* Test weights-18: error paths and their return codes
* verified: negative 402, string weight 109, missing reference 601, unknown
* margin 111, unknown option 198, no using 100, abbreviated name 111
* ==============================================================================
display as text "{hline 70}"
display as text "TEST weights-18: errors"
sysuse auto, clear
generate double w = 1
replace w = -1 in 3
capture driftcheck weights freeze w using neg
assert _rc == 402
capture confirm file neg.dta
assert _rc
capture driftcheck weights w using wauto
assert _rc == 402
* a negative weight outside if/in is not checked
driftcheck weights freeze w if _n != 3 using neg
confirm file neg.dta
driftcheck weights freeze w in 4/74 using neg, replace
capture driftcheck weights make using neg2
assert _rc == 109
replace w = 1
capture driftcheck weights w using no_such_ref
assert _rc == 601
capture driftcheck weights freeze w using bad, margins(nosuchvar)
assert _rc == 111
capture driftcheck weights freeze w using bad, bogus
assert _rc == 198
capture driftcheck weights freeze w
assert _rc == 100
capture driftcheck weights w
assert _rc == 100
* these checks assume varabbrev off (abbreviations refused); keep the
* caller's setting and restore it afterward
local _va = c(varabbrev)
quietly set varabbrev off
* varabbrev off: an abbreviation of a variable name is refused
generate double wlong = 1
capture driftcheck weights wlon using bad
assert _rc == 111
capture driftcheck weights freeze wlong using bad, margins(foreig)
assert _rc == 111
quietly set varabbrev `_va'
capture driftcheck weights
assert _rc == 100

* ==============================================================================
* Test weights-19: names that are prefixes of other names
* verified: weight wt (not wt2) and margin rep (not rep78) are the ones used
* ==============================================================================
display as text "{hline 70}"
display as text "TEST weights-19: prefix names"
sysuse auto, clear
generate double wt = 1 + (foreign == 1)
generate double wt2 = 1 + 10 * (_n == 1)
generate byte rep = rep78 >= 4 if !missing(rep78)
generate byte all = 1
_t_ess wt all
local e = r(ess)
driftcheck weights freeze wt using wpre, margins(rep)
assert reldif(r(ess), `e') < 1e-12
preserve
use wpre, clear
quietly count if margin == "rep78"
assert r(N) == 0
quietly count if margin == "rep"
assert r(N) == 2
local wn : char _dta[driftcheck_weights]
assert "`wn'" == "wt"
restore
_t_share wt rep 1 all
local s = r(share)
_t_ref wpre.dta rep 1
assert reldif(r(share), `s') < 1e-6
driftcheck weights wt using wpre, margins(rep)
assert r(margins_differ) == 0
* wt2 against the wt reference: the largest weight 11 > 2 * 2, and shares move
driftcheck weights wt2 using wpre, margins(rep) nostop
assert r(warnings) >= 1
assert r(margins_differ) == 2

* ==============================================================================
* Test weights-20: log() writes a hash-chained ledger line per compare
* verified: 3 lines, fields (check, reference, n, ess=, status, detail),
* each line's SHA-256 and the chain recomputed independently in Python
* ==============================================================================
display as text "{hline 70}"
display as text "TEST weights-20: log"
capture erase wlog.txt
sysuse auto, clear
generate double w = 7
driftcheck weights w using wauto, margins(foreign rep78) log(wlog.txt)
replace w = 30 in 1
driftcheck weights w using wauto, log(wlog.txt) nostop essdrop(0.5)
sysuse auto, clear
generate double w = 7
replace w = 14 if foreign == 1
capture driftcheck weights w using wauto, margins(foreign rep78) log(wlog.txt)
assert _rc == 9
* freeze does not write to the log
driftcheck weights freeze w using wauto_b
confirm file wlog.txt
python:
import hashlib
from sfi import Macro
lines = [l.rstrip("\n") for l in open("wlog.txt", encoding="utf-8")]
data = [l for l in lines if l and not l.startswith("#")]
ok = 1
prev = "start"
for i, l in enumerate(data):
    f = l.split("\t")
    if len(f) != 12: ok = 0
    if hashlib.sha256("\t".join(f[:-1]).encode("utf-8")).hexdigest() != f[-1]: ok = 0
    if f[-2] != prev: ok = 0
    if f[0] != str(i + 1): ok = 0
    prev = f[-1]
    for j, name in [(2, "check"), (3, "ref"), (6, "n"), (7, "stat"), (8, "status"), (9, "detail")]:
        Macro.setLocal("L%d_%s" % (i + 1, name), f[j].strip())
Macro.setLocal("nlines", str(len(data)))
Macro.setLocal("chain_ok", str(ok))
end
assert `nlines' == 3
assert `chain_ok' == 1
assert "`L1_check'" == "weights w"
assert "`L1_ref'" == "wauto.dta"
assert "`L1_n'" == "74"
assert "`L1_status'" == "pass"
assert "`L1_detail'" == "margins=0 warnings=0"
* ESS of all-equal weights is 74.0
assert ustrregexm("`L1_stat'", "^ess= *74\.0$")
* line 2: no margins requested, so the 7 frozen margin rows are unmatched;
* essdrop(0.5) silences the ESS warning, the largest weight 30 > 2*7 warns
assert "`L2_status'" == "stop"
assert "`L2_detail'" == "margins=7 warnings=1"
* ESS with one weight 30 among 73 sevens, rounded to 0.1
local e2 = (73*7 + 30)^2 / (73*49 + 900)
assert ustrregexm("`L2_stat'", "^ess= *" + subinstr(strofreal(`e2', "%9.1f"), " ", "", .) + "$")
assert "`L3_status'" == "stop"
* a tampered line breaks the chain
python:
lines = open("wlog.txt", encoding="utf-8").read().split("\n")
for k, l in enumerate(lines):
    if l.startswith("2\t"):
        lines[k] = l.replace("stop", "pass", 1)
open("wlog_bad.txt", "w", encoding="utf-8").write("\n".join(lines))
import hashlib
from sfi import Macro
data = [l for l in lines if l and not l.startswith("#")]
bad = 0
for l in data:
    f = l.split("\t")
    if hashlib.sha256("\t".join(f[:-1]).encode("utf-8")).hexdigest() != f[-1]: bad += 1
Macro.setLocal("nbad", str(bad))
end
assert `nbad' == 1

* ==============================================================================
* Test weights-21: rows added and dropped change shares and n, not just ESS
* verified: appending copies of the data leaves shares and ESS/n unchanged;
* dropping one race group changes shares
* ==============================================================================
display as text "{hline 70}"
display as text "TEST weights-21: rows added and dropped"
_t_data
expand 2
_t_ess w one
assert reldif(r(ess), 2 * `ess_hand') < 1e-10
driftcheck weights w using wref, margins(race married)
assert r(margins_differ) == 0
assert r(warnings) == 0
_t_data
drop if race == 2
capture driftcheck weights w using wref, margins(race married)
assert _rc == 9

* ==============================================================================
* Test weights-22: warnings alone do not stop; the ledger status is "warn"
* verified: rc 0 without nostop when only the ESS and largest-weight rules
* fire; ESS (73*7+30)^2/(73*49+900) by hand; ledger line status warn, detail
* margins=0 warnings=2; no "margin shares" line when margins() is not given
* ==============================================================================
display as text "{hline 70}"
display as text "TEST weights-22: warn status"
sysuse auto, clear
generate double w = 7
driftcheck weights freeze w using wplain
replace w = 30 in 1
local e22 = (73*7 + 30)^2 / (73*49 + 900)
* the ESS share falls by more than 0.10 and 30 > 2 * 7: both rules fire
assert 1 - (`e22' / 74) > 0.10
capture erase wlog22.txt
capture log close _tw
log using out22.log, text replace name(_tw)
driftcheck weights w using wplain, log(wlog22.txt)
* (log close clears r(), so the results are checked before it)
assert reldif(r(ess), `e22') < 1e-12
assert r(ess_ref) == 74
assert r(margins_differ) == 0
assert r(warnings) == 2
log close _tw
_t_grep out22.log "^  warning: "
assert r(n) == 2
_t_grep out22.log "margin shares that differ"
assert r(n) == 0
_t_grep out22.log "weighted margins match"
assert r(n) == 0
_t_grep out22.log "largest weight is more than 2 times"
assert r(n) == 1
python:
from sfi import Macro
data = [l.rstrip("\n") for l in open("wlog22.txt", encoding="utf-8") if l.strip() and not l.startswith("#")]
f = data[0].split("\t")
Macro.setLocal("n22", str(len(data)))
Macro.setLocal("st22", f[8].strip())
Macro.setLocal("de22", f[9].strip())
Macro.setLocal("nn22", f[6].strip())
end
assert `n22' == 1
assert "`st22'" == "warn"
assert "`de22'" == "margins=0 warnings=2"
assert "`nn22'" == "74"

* ==============================================================================
* Test weights-23: what compare displays matches what it returns
* verified: the table of differing shares has r(margins_differ) rows; one
* "warning:" line per r(warnings); the Kish ESS and the reference ESS shown
* equal the hand values at %9.1f; note, signature, nostop, and match messages
* ==============================================================================
display as text "{hline 70}"
display as text "TEST weights-23: displayed output"
_t_data
replace w = 3 * w if race == 2
_t_ess w one
local e23 = strtrim(string(r(ess), "%9.1f"))
capture log close _tw
log using out23.log, text replace name(_tw)
driftcheck weights w using wref, margins(race married) nostop
local md = r(margins_differ)
local nw = r(warnings)
log close _tw
assert `md' == 5
_t_grep out23.log "^  (race|married) +[0-9]+ +[0-9.]+ +[0-9.]+$"
assert r(n) == `md'
_t_grep out23.log "^  margin +level +reference +now$"
assert r(n) == 1
_t_grep out23.log "^  warning: "
assert r(n) == `nw'
_t_grep out23.log "^  Kish effective sample size `e23' "
assert r(n) == 1
local er = strtrim(string(`ess_hand', "%9.1f"))
_t_grep out23.log "^  reference: effective sample size `er' .*largest weight 3$"
assert r(n) == 1
_t_grep out23.log "margin shares that differ from the reference: 5$"
assert r(n) == 1
_t_grep out23.log "not stopping"
assert r(n) == 1
_t_grep out23.log "^Reference: wref.dta, unchanged since it was frozen$"
assert r(n) == 1
_t_grep out23.log "^  note: raked to race and married$"
assert r(n) == 1
* unchanged data: the match message, a zero count, no table
_t_data
capture log close _tw
log using out23b.log, text replace name(_tw)
driftcheck weights w using wref, margins(race married)
log close _tw
_t_grep out23b.log "^The weighted margins match the reference.$"
assert r(n) == 1
_t_grep out23b.log "margin shares that differ from the reference: 0$"
assert r(n) == 1
_t_grep out23b.log "^  margin +level"
assert r(n) == 0
_t_grep out23b.log "not stopping"
assert r(n) == 0
* unsigned (allowunsigned) and edited references say so
sysuse auto, clear
generate double w = 7
capture log close _tw
log using out23c.log, text replace name(_tw)
driftcheck weights w using wauto_unsigned, margins(foreign rep78) allowunsigned
capture noisily driftcheck weights w using wauto_edited, margins(foreign rep78)
log close _tw
assert _rc == 9
_t_grep out23c.log "wauto_unsigned.dta, not signed, so edits cannot be detected$"
assert r(n) == 1
_t_grep out23c.log "wauto_edited.dta has changed since it was frozen$"
assert r(n) == 1
_t_grep out23c.log "edited after it was frozen$"
assert r(n) == 1

* ==============================================================================
* Test weights-24: the ESS rule compares ESS as a share of n, not ESS itself
* verified: keeping half the rows (same weight mix) halves ESS exactly and
* gives no warning; equal weights raise ESS/n and never warn, even with
* essdrop(0); a small drop is flagged exactly when it exceeds essdrop()
* ==============================================================================
display as text "{hline 70}"
display as text "TEST weights-24: essdrop uses ESS/n"
clear
set obs 200
generate double w = 1 + mod(_n, 4)
generate byte one = 1
_t_ess w one
local eref = r(ess)
driftcheck weights freeze w using wr24
keep in 1/100
_t_ess w one
assert reldif(r(ess), `eref' / 2) < 1e-12
* essdrop(1e-6), not smaller: the frozen ESS is a float in 0.2.0 (Test 36)
driftcheck weights w using wr24, essdrop(1e-6)
assert reldif(r(ess), `eref' / 2) < 1e-12
assert reldif(r(ess_ref), `eref') < 1e-6
assert r(warnings) == 0
* equal weights: ESS = n = 100, ESS/n rises to 1
replace w = 2.5
driftcheck weights w using wr24, essdrop(0)
assert reldif(r(ess), 100) < 1e-12
assert r(warnings) == 0
* one weight 4 (row 3) raised to 4.5: a small fall in ESS/n
replace w = 1 + mod(_n, 4)
assert w[3] == 4
replace w = 4.5 in 3
_t_ess w one
local drop = 1 - (r(ess) / 100) / (`eref' / 200)
assert `drop' > 0 & `drop' < 0.01
driftcheck weights w using wr24
assert r(warnings) == 0
driftcheck weights w using wr24, essdrop(0)
assert r(warnings) == 1
driftcheck weights w using wr24, essdrop(`=`drop' * 0.999')
assert r(warnings) == 1
driftcheck weights w using wr24, essdrop(`=`drop' * 1.001')
assert r(warnings) == 0
* 4.5 is not more than 2 times the frozen largest weight 4
assert 4.5 <= 2 * 4

* ==============================================================================
* Test weights-25: zero weights count in n but not in ESS; a zero-weight level
* verified: n 74 with 10 zero weights; ESS and shares by hand; a level that
* only zero-weight rows hold has share 0; a 1e-12 weight on it passes, and
* giving the zero rows weight 1 stops
* ==============================================================================
display as text "{hline 70}"
display as text "TEST weights-25: zero weights"
sysuse auto, clear
generate double w = cond(_n <= 10, 0, 1 + mod(_n, 3))
generate byte zc = cond(_n <= 10, 2, foreign)
generate byte one = 1
_t_ess w one
local e25 = r(ess)
assert r(n) == 74
driftcheck weights freeze w using wr25, margins(zc)
assert reldif(r(ess), `e25') < 1e-12
_t_ref wr25.dta _summary 1
assert r(share) == 74
_t_ref wr25.dta zc 2
assert r(N) == 1
assert r(share) == 0
foreach l in 0 1 {
    _t_share w zc `l' one
    local s = r(share)
    _t_ref wr25.dta zc `l'
    assert reldif(r(share), `s') < 1e-6
}
replace w = 1e-12 in 1
driftcheck weights w using wr25, margins(zc)
assert r(margins_differ) == 0
replace w = 1 in 1/10
capture driftcheck weights w using wr25, margins(zc)
assert _rc == 9
driftcheck weights w using wr25, margins(zc) nostop
assert r(margins_differ) == 3

* ==============================================================================
* Test weights-26: freeze ignores the compare-only options and log()
* verified: log(), nostop, allowunsigned, tolerance(), essdrop(), maxratio()
* given to freeze change nothing in the reference and write no ledger; the
* default note is empty
* ==============================================================================
display as text "{hline 70}"
display as text "TEST weights-26: freeze with compare options"
sysuse auto, clear
generate double w = 1 + foreign + mod(_n, 4)
capture erase fz26.txt
driftcheck weights freeze w using wr26a, margins(foreign rep78)
driftcheck weights freeze w using wr26b, margins(foreign rep78) log(fz26.txt) ///
    nostop allowunsigned tolerance(0.5) essdrop(0.9) maxratio(10)
capture confirm file fz26.txt
assert _rc == 601
preserve
use wr26a, clear
local nt : char _dta[driftcheck_note]
assert `"`nt'"' == ""
rename share s1
merge 1:1 margin level using wr26b
assert _merge == 3
assert s1 == share
restore

* ==============================================================================
* Test weights-27: file names with spaces and a note with quotes and commas
* verified: the reference and ledger with spaces in their names are written;
* the note is stored exactly; the ledger reference field is the base name
* ==============================================================================
display as text "{hline 70}"
display as text "TEST weights-27: spaces and quotes"
sysuse auto, clear
generate double w = 1 + foreign
capture erase "my log 27.txt"
driftcheck weights freeze w using "w ref 27", margins(foreign) note(`"he said "hi", twice"')
confirm file "w ref 27.dta"
preserve
use "w ref 27", clear
local nt : char _dta[driftcheck_note]
assert `"`nt'"' == `"he said "hi", twice"'
restore
driftcheck weights w using "w ref 27.dta", margins(foreign) log("my log 27.txt")
assert r(margins_differ) == 0
confirm file "my log 27.txt"
python:
from sfi import Macro
data = [l.rstrip("\n") for l in open("my log 27.txt", encoding="utf-8") if l.strip() and not l.startswith("#")]
f = data[0].split("\t")
Macro.setLocal("n27", str(len(data)))
Macro.setLocal("ref27", f[3].strip())
Macro.setLocal("st27", f[8].strip())
end
assert `n27' == 1
assert "`ref27'" == "w ref 27.dta"
assert "`st27'" == "pass"

* ==============================================================================
* Test weights-28: the data in memory are unchanged by every path
* verified: datasignature and sort order after freeze, a pass, a stop (r(9)),
* a refused overwrite (r(602)), and a reference that is not a weights
* reference (r(111): the share variable is missing)
* ==============================================================================
display as text "{hline 70}"
display as text "TEST weights-28: data in memory survive"
sysuse auto, clear
generate double w = 1 + mod(_n, 3)
sort price
quietly datasignature
local sig `"`r(datasignature)'"'
driftcheck weights freeze w using wr28, margins(foreign)
quietly datasignature
assert `"`r(datasignature)'"' == `"`sig'"'
assert "`: sortedby'" == "price"
driftcheck weights w using wr28, margins(foreign)
quietly datasignature
assert `"`r(datasignature)'"' == `"`sig'"'
assert "`: sortedby'" == "price"
capture driftcheck weights freeze w using wr28, margins(foreign)
assert _rc == 602
quietly datasignature
assert `"`r(datasignature)'"' == `"`sig'"'
assert "`: sortedby'" == "price"
* a plain driftcheck freeze of the data is not a weights reference
driftcheck freeze using plain28
capture driftcheck weights w using plain28, margins(foreign)
assert _rc == 111
quietly datasignature
assert `"`r(datasignature)'"' == `"`sig'"'
assert "`: sortedby'" == "price"
replace w = 5 * w if foreign
quietly datasignature
local sig `"`r(datasignature)'"'
capture driftcheck weights w using wr28, margins(foreign)
assert _rc == 9
quietly datasignature
assert `"`r(datasignature)'"' == `"`sig'"'
assert "`: sortedby'" == "price"

* ==============================================================================
* Test weights-29: value-labeled codes, negative and large codes, extended missing
* verified: levels stored as the exact codes -5 and 1000000, not label text;
* shares by hand; .a is not a level but its rows stay in the denominator
* ==============================================================================
display as text "{hline 70}"
display as text "TEST weights-29: labeled, negative, large, and .a codes"
sysuse auto, clear
generate double w = 1 + mod(_n, 5)
generate long code = cond(foreign, -5, 1000000)
replace code = .a in 1/3
label define cl29 -5 "foreign" 1000000 "domestic"
label values code cl29
generate byte one = 1
driftcheck weights freeze w using wr29, margins(code foreign)
local tot 0
foreach l in -5 1000000 {
    _t_share w code `l' one
    local s = r(share)
    _t_ref wr29.dta code `l'
    assert r(N) == 1
    assert reldif(r(share), `s') < 1e-6
    local tot = `tot' + r(share)
}
quietly summarize w in 1/3
local wa = r(sum)
quietly summarize w
assert reldif(`tot', 1 - `wa' / r(sum)) < 1e-6
preserve
use wr29, clear
quietly count if margin == "code"
assert r(N) == 2
assert inlist(level, -5, 1000000) if margin == "code"
restore
driftcheck weights w using wr29, margins(code foreign)
assert r(margins_differ) == 0

* ==============================================================================
* Test weights-30: missing weights at compare time
* verified: against the reference frozen with 7 missing weights (Test 14) the
* same data pass; one more missing weight lowers n, ESS matches the hand value,
* and margins_differ equals the independent count of moved race shares
* ==============================================================================
display as text "{hline 70}"
display as text "TEST weights-30: missing weights in compare"
_t_data
replace w = . in 1/7
driftcheck weights w using wmiss, margins(race)
assert r(margins_differ) == 0
assert reldif(r(ess), `ess_nm') < 1e-12
assert reldif(r(ess_ref), `ess_nm') < 1e-6
replace w = . in 8
generate byte nm = !missing(w)
_t_ess w nm
local e30 = r(ess)
assert r(n) == 2246 - 8
local expect 0
foreach l in 1 2 3 {
    _t_share w race `l' nm
    local s = r(share)
    _t_ref wmiss.dta race `l'
    if abs(`s' - r(share)) > 1e-6 local ++expect
}
driftcheck weights w using wmiss, margins(race) nostop
assert reldif(r(ess), `e30') < 1e-12
assert r(margins_differ) == `expect'

* ==============================================================================
* Test weights-31: the default tolerance (1e-6) on both sides of the boundary
* verified: a share moved by 5e-7 passes and one moved by 2e-6 stops, with no
* tolerance() given; the moves computed independently
* ==============================================================================
display as text "{hline 70}"
display as text "TEST weights-31: default tolerance boundary"
clear
set obs 1000
generate double w = 1
generate byte g = _n <= 500
generate byte one = 1
driftcheck weights freeze w using wr31, margins(g)
replace w = 1.001 in 1
_t_share w g 1 one
local d1 = abs(r(share) - 0.5)
assert `d1' > 4e-7 & `d1' < 6e-7
driftcheck weights w using wr31, margins(g)
assert r(margins_differ) == 0
replace w = 1.004 in 1
_t_share w g 1 one
local d2 = abs(r(share) - 0.5)
assert `d2' > 1.5e-6 & `d2' < 2.5e-6
capture driftcheck weights w using wr31, margins(g)
assert _rc == 9
driftcheck weights w using wr31, margins(g) nostop
assert r(margins_differ) == 2

* ==============================================================================
* Known bugs in driftcheck 0.2.0 (correct behavior asserted; these come last
* so the tests above run first)
* ==============================================================================

* ==============================================================================
* Test weights-32: help says the 99th percentile is stored in the reference
* verified: a _summary row equals the 99th percentile (here p99 differs from
* every other stored summary)
* BUG: p99 is displayed but never saved to the reference
* ==============================================================================
display as text "{hline 70}"
display as text "TEST weights-32: p99 stored"
clear
set obs 1000
generate double w = 1 + mod(_n, 97) / 10
replace w = 50 in 1
quietly summarize w, detail
local p99 = r(p99)
assert `p99' != r(max) & `p99' != r(N) & `p99' != r(sum)
driftcheck weights freeze w using wp99
preserve
use wp99, clear
quietly count if margin == "_summary" & reldif(share, `p99') < 1e-6
* BUG: p99 not stored in the frozen reference
assert r(N) == 1
restore

* ==============================================================================
* Test weights-33: freezing an empty sample is refused
* verified: if/in that select no rows gives r(2000), as driftcheck freeze does
* BUG: weights freeze saves a reference with n = 0 and a missing ESS
* ==============================================================================
display as text "{hline 70}"
display as text "TEST weights-33: empty sample"
sysuse auto, clear
generate double w = 1
capture driftcheck weights freeze w if price < 0 using wempty
* BUG: empty sample frozen without error
assert _rc == 2000

* ==============================================================================
* Test weights-34: a string margin variable is refused cleanly
* verified: margins() with a string variable gives a type mismatch r(109)
* before anything is computed
* BUG: string margins fail mid-run with "<level> not found" r(111)
* ==============================================================================
display as text "{hline 70}"
display as text "TEST weights-34: string margin"
sysuse auto, clear
generate double w = 1
generate str8 origin = cond(foreign, "foreign", "domestic")
capture driftcheck weights freeze w using wstr, margins(origin)
* BUG: string margin variable gives r(111) "domestic not found"
assert _rc == 109

* ==============================================================================
* Test weights-35: a float margin with non-integer codes gets the right shares
* verified: shares of codes 0.1 and 0.7 (float) equal the aweighted means
* BUG: the 0.1 level gets share 0, because the float variable never equals
* the double literal 0.1 in the if condition
* ==============================================================================
display as text "{hline 70}"
display as text "TEST weights-35: float margin codes"
clear
set obs 10
generate double w = _n
generate float m = cond(_n <= 4, 0.1, 0.7)
generate byte one = 1
driftcheck weights freeze w using wfloat, margins(m)
preserve
use wfloat, clear
quietly summarize share if margin == "m"
* BUG: shares of a float margin with non-integer codes are wrong (sum 0.818)
assert reldif(r(sum), 1) < 1e-6
quietly summarize share if margin == "m" & level < 0.5
assert reldif(r(mean), 10/55) < 1e-6
restore

* ==============================================================================
* Test weights-36: frozen shares and summaries keep double precision
* verified: share is stored as double; the frozen ESS and sum of weights equal
* the hand values to 1e-12 (a population-scale sum of weights included)
* BUG: postfile declares "double level share", which makes only level a
* double; share (all margin shares, n, sum, ESS, max, CV) is a float
* ==============================================================================
display as text "{hline 70}"
display as text "TEST weights-36: double precision in the reference"
clear
set obs 1000
generate double w = 30000 + _n + 1/3
generate byte one = 1
_t_ess w one
local ess_h = r(ess)
local sumw_h = r(sumw)
driftcheck weights freeze w using wdbl
preserve
use wdbl, clear
* BUG: share is stored as float
assert "`: type share'" == "double"
quietly summarize share if margin == "_summary" & level == 2, meanonly
assert reldif(r(mean), `sumw_h') < 1e-12
quietly summarize share if margin == "_summary" & level == 3, meanonly
assert reldif(r(mean), `ess_h') < 1e-12
restore

* ==============================================================================
* Test weights-37: a margin named twice is frozen once
* verified: the reference has one row per (margin, level), so a compare with
* the same margins() runs
* BUG: margins(foreign foreign) writes duplicate rows; compare then fails r(459)
* ==============================================================================
display as text "{hline 70}"
display as text "TEST weights-37: margin named twice"
sysuse auto, clear
generate double w = 1 + foreign
driftcheck weights freeze w using wdup, margins(foreign foreign)
preserve
use wdup, clear
* BUG: duplicate (margin, level) rows in the reference
capture isid margin level
assert _rc == 0
restore
capture driftcheck weights w using wdup, margins(foreign foreign)
assert _rc == 0

* ==============================================================================
* Test weights-38: weights that sum to zero are refused at freeze
* verified: all-zero weights give r(2000) (no weighted observations), as an
* empty sample should
* BUG: the reference is saved with missing shares and ESS; comparing the same
* data then stops (r(9)) with 2 margins "differing" and an ESS warning
* ==============================================================================
display as text "{hline 70}"
display as text "TEST weights-38: all-zero weights"
sysuse auto, clear
generate double w = 0
capture driftcheck weights freeze w using wzero, margins(foreign)
* BUG: all-zero weights frozen without error
assert _rc == 2000

display as result "BATTERY weights PASSED"
