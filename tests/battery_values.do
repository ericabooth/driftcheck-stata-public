* ==============================================================================
* battery_values.do: test battery for driftcheck values
* Tests tolerance() at its boundary (near zero, large, negative values), list(),
* nostop, saving(), allowunsigned, alpha(), digits() and the three digit
* checks, the setting options (llm() fingerprint() temperature() seed()
* prompt()), log(), missing values, rows added and dropped, string and
* multi-variable ids, error codes, and every returned result, each against an
* independent calculation where one exists.
* Run from any scratch directory:
*   stata-mp -b do battery_values.do "<package folder>"
* Judge by the log: it ends with "BATTERY values PASSED", and it has no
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
global dcw "`tf'_values"
mkdir "$dcw"
cd "$dcw"

* ==============================================================================
* helpers
* ==============================================================================
* mkpair: memory holds id variables, x (value now) and xr (reference value),
* and optionally inref/innow flags; save the reference (frozen, or plain with
* nofreeze) and leave the "now" data in memory
capture program drop mkpair
program define mkpair
    syntax anything(name=ref), id(varlist) [noFREEZE]
    preserve
    capture confirm variable inref, exact
    if !_rc quietly keep if inref
    keep `id' xr
    rename xr x
    if "`freeze'" == "" quietly driftcheck freeze using `ref', replace
    else quietly save `ref', replace
    restore
    capture confirm variable innow, exact
    if !_rc quietly keep if innow
    capture drop inref
    capture drop innow
    drop xr
end

* mandig: the three digit checks computed independently (string digits,
* Fisher's exact test by summing hypergeometric probabilities, chi-squared by
* hand, first digits from scientific notation) on matched rows
capture program drop mandig
program define mandig, rclass
    syntax [if], now(varname) ref(varname) digits(integer) alpha(real)
    marksample touse, novarlist
    tempvar dn dr
    quietly generate str1 `dn' = substr(string(round(abs(`now') * 10^`digits'), "%21.0f"), -1, 1) if `touse' & !missing(`now')
    quietly generate str1 `dr' = substr(string(round(abs(`ref') * 10^`digits'), "%21.0f"), -1, 1) if `touse' & !missing(`ref')
    quietly count if `dn' != ""
    local nd = r(N)
    quietly count if inlist(`dn', "0", "5")
    local hn = r(N)
    quietly count if `dr' != ""
    local ndr = r(N)
    quietly count if inlist(`dr', "0", "5")
    local hr = r(N)
    return scalar nd = `nd'
    return scalar ndr = `ndr'
    return scalar hn = `hn'
    return scalar hr = `hr'
    local nwarn 0
    * Fisher's exact test, two-sided: sum of table probabilities <= observed
    local NN = `nd' + `ndr'
    local K = `hn' + `hr'
    if `K' == 0 | `K' == `NN' local p 1
    else {
        local p0 = hypergeometricp(`NN', `K', `ndr', `hr')
        local p 0
        forvalues j = `=max(0, `ndr' - (`NN' - `K'))'/`=min(`K', `ndr')' {
            local pj = hypergeometricp(`NN', `K', `ndr', `j')
            if `pj' <= `p0' * (1 + 1e-7) local p = `p' + `pj'
        }
        local p = min(1, `p')
    }
    return scalar p_heap = `p'
    if `hn'/`nd' > `hr'/`ndr' & `p' < `alpha' local ++nwarn
    * last digits: chi-squared against an even spread, 9 df
    local haslast = `nd' >= 30 & `ndr' >= 30
    return scalar haslast = `haslast'
    if `haslast' {
        foreach w in now ref {
            local dv = cond("`w'" == "now", "`dn'", "`dr'")
            quietly count if `dv' != ""
            local n = r(N)
            local chi 0
            forvalues d = 0/9 {
                quietly count if `dv' == "`d'"
                local chi = `chi' + (r(N) - `n'/10)^2 / (`n'/10)
            }
            local pl_`w' = chi2tail(9, `chi')
            return scalar p_last_`w' = `pl_`w''
        }
        if `pl_now' < `alpha' & `pl_ref' >= `alpha' local ++nwarn
    }
    * Benford: positive values, n >= 50, spanning two orders of magnitude
    local hasben 1
    foreach w in now ref {
        quietly summarize ``w'' if `touse' & ``w'' > 0 & !missing(``w'')
        if r(N) < 50 | r(max) / r(min) < 100 local hasben 0
    }
    return scalar hasben = `hasben'
    if `hasben' {
        foreach w in now ref {
            tempvar fd
            quietly generate str1 `fd' = substr(string(``w'', "%21.15e"), 1, 1) if `touse' & ``w'' > 0 & !missing(``w'')
            quietly count if `fd' != ""
            local n = r(N)
            local chi 0
            forvalues d = 1/9 {
                quietly count if `fd' == "`d'"
                local e = `n' * log10(1 + 1/`d')
                local chi = `chi' + (r(N) - `e')^2 / `e'
            }
            local pb_`w' = chi2tail(8, `chi')
            return scalar p_ben_`w' = `pb_`w''
            drop `fd'
        }
        if `pb_now' < `alpha' & `pb_ref' >= `alpha' local ++nwarn
    }
    return scalar nwarn = `nwarn'
end

* fcount: how many times a text occurs in a file
capture program drop fcount
program define fcount, rclass
    args fn text
    mata: s = invtokens(cat(st_local("fn"))', char(10)); st_local("c", strofreal((strlen(s) - strlen(subinstr(s, st_local("text"), ""))) / strlen(st_local("text"))))
    return scalar n = `c'
end

* ==============================================================================
* Test values-1: defaults, every value agrees
* Verifies r(N), r(within), r(outside), r(missing), r(new), r(maxdiff),
* r(tolerance)=1e-6 default, r(warnings), no digit results without digits(),
* memory unchanged, the using name with and without .dta, and a numeric
* variable with value labels.
* ==============================================================================
display as text "{hline 70}"
display as text "TEST values-1: defaults, all agree"
clear
set obs 25
generate id = _n
generate double x = (_n - 13) * 3.25
generate double xr = x
mkpair v1_ref, id(id)
label define xl -39 "low" 0 "zero" 39 "high"
label values x xl
datasignature
local sig `"`r(datasignature)'"'
driftcheck values x using v1_ref, id(id)
assert r(N) == 25
assert r(within) == 25
assert r(outside) == 0
assert r(missing) == 0
assert r(new) == 0
assert r(maxdiff) == 0
assert r(tolerance) == 1e-6
assert r(warnings) == 0
assert missing(r(p_heap)) & missing(r(p_lastdigit)) & missing(r(p_benford))
datasignature
assert `"`r(datasignature)'"' == `"`sig'"'
driftcheck values x using v1_ref.dta, id(id)
assert r(N) == 25 & r(within) == 25
* a single row is a valid comparison too
preserve
keep in 13
driftcheck values x using v1_ref, id(id) nostop
assert r(N) == 25 & r(within) == 1 & r(missing) == 24
restore

* ==============================================================================
* Test values-2: default tolerance at zero, exactly at 1e-6 passes
* Verifies |now - ref| <= 1e-6 * max(1, |ref|) at ref = 0: +-1e-6 within,
* +-1.0000001e-6 outside, against hand-set expected statuses in saving().
* ==============================================================================
display as text "{hline 70}"
display as text "TEST values-2: default tolerance near zero"
clear
input id double xr double x str9 expect
1 0 1e-6 "within"
2 0 -1e-6 "within"
3 0 0 "within"
4 0 1.0000001e-6 "outside"
5 0 -1.0000001e-6 "outside"
6 0.5 0.5 "within"
end
mkpair v2_ref, id(id)
driftcheck values x using v2_ref, id(id) nostop saving(v2_out, replace)
assert r(N) == 6 & r(within) == 4 & r(outside) == 2 & r(missing) == 0
assert reldif(r(maxdiff), 1.0000001e-6) < 1e-12
assert r(tolerance) == 1e-6
merge 1:1 id using v2_out, assert(match) nogenerate
assert status == expect
* the stop path: same data, no nostop, gives r(9)
drop x_ref difference status
capture driftcheck values x using v2_ref, id(id)
assert _rc == 9
assert r(outside) == 2

* ==============================================================================
* Test values-3: tolerance() boundary, absolute near zero and relative for
* large and negative values
* Verifies with tolerance 2^-10 (exact in binary): at the threshold passes,
* just above fails, for refs 0, 0.5, 0.25, 1024, -2048, 2^20, -2^20.
* ==============================================================================
display as text "{hline 70}"
display as text "TEST values-3: tolerance boundary"
clear
input id double xr double x str9 expect
1  0         0.0009765625     "within"
2  0        -0.0009765625     "within"
3  0         0                "outside"
4  0.5       0.5009765625     "within"
5  0.25      0.251953125      "outside"
6  1024      1025             "within"
7  1024      1025.0009765625  "outside"
8  -2048     -2050            "within"
9  -2048     -2046            "within"
10 -2048     -2050.001953125  "outside"
11 1048576   1049600          "within"
12 1048576   1049601          "outside"
13 -1048576  -1047552         "within"
14 -1048576  -1047551         "outside"
end
* row 3: 2^-10 + 2^-30 above zero, just past the absolute threshold
replace x = 2^-10 + 2^-30 in 3
* the design itself, checked by the formula
generate byte myok = abs(x - xr) <= 2^-10 * max(1, abs(xr))
assert myok == (expect == "within")
drop myok
mkpair v3_ref, id(id)
driftcheck values x using v3_ref, id(id) tolerance(0.0009765625) nostop saving(v3_out, replace)
assert r(N) == 14 & r(within) == 8 & r(outside) == 6 & r(missing) == 0 & r(new) == 0
assert r(maxdiff) == 1025
assert r(tolerance) == 2^-10
preserve
merge 1:1 id using v3_out, assert(match) nogenerate
assert status == expect
restore
* stop gives r(9), and the results are the same
capture driftcheck values x using v3_ref, id(id) tolerance(0.0009765625)
assert _rc == 9
assert r(within) == 8 & r(outside) == 6
* tolerance(0): exact equality only
clear
set obs 10
generate id = _n
generate double xr = _n * 1.1
generate double x = xr
replace x = xr + 2^-40 in 4
mkpair v3b_ref, id(id)
driftcheck values x using v3b_ref, id(id) tolerance(0) nostop
assert r(within) == 9 & r(outside) == 1 & r(tolerance) == 0
assert reldif(r(maxdiff), 2^-40) < 0.01
* a large tolerance lets everything through
driftcheck values x using v3b_ref, id(id) tolerance(1)
assert r(within) == 10 & r(outside) == 0

* ==============================================================================
* Test values-4: missing values on either side, rows added and dropped,
* string id
* Verifies both missing (also .a vs .) = same, missing now = missing, missing
* in the reference = outside, dropped row = missing, added row = new and not
* in r(N); statuses in saving() and r(maxdiff) over matched non-missing rows.
* ==============================================================================
display as text "{hline 70}"
display as text "TEST values-4: missing values, rows added and dropped, string id"
clear
input str2 id double xr double x byte inref byte innow str9 expect
"a" 1 1     1 1 "within"
"b" . .     1 1 "same"
"c" .a .    1 1 "same"
"d" 2 .     1 1 "missing"
"e" . 3     1 1 "outside"
"f" 4 4     1 0 "missing"
"g" 5 5     0 1 "new row"
"h" 6 6.5   1 1 "outside"
end
preserve
keep id expect
save v4_expect, replace
restore
drop expect
mkpair v4_ref, id(id)
assert _N == 7
datasignature
local sig `"`r(datasignature)'"'
driftcheck values x using v4_ref, id(id) nostop saving(v4_out, replace)
assert r(N) == 7
assert r(within) == 3
assert r(outside) == 2
assert r(missing) == 2
assert r(new) == 1
assert r(maxdiff) == 0.5
datasignature
assert `"`r(datasignature)'"' == `"`sig'"'
preserve
use v4_out, clear
assert _N == 8
merge 1:1 id using v4_expect, assert(match) nogenerate
assert status == expect
assert difference == x - x_ref if status == "outside" & !missing(x_ref)
assert missing(difference) if status == "new row"
restore
capture driftcheck values x using v4_ref, id(id)
assert _rc == 9
* every value missing now: all drift, no largest difference
replace x = .
driftcheck values x using v4_ref, id(id) nostop
assert r(N) == 7 & r(missing) == 4 & r(within) == 3 & r(outside) == 0
assert missing(r(maxdiff))
* ids that do not overlap at all: no row matches, so the run stops with
* r(2000), as driftcheck labels does (reformatted ids, for example)
clear
input str2 id double x
"zz" 1
"yy" 2
end
capture driftcheck values x using v4_ref, id(id)
assert _rc == 2000

* ==============================================================================
* Test values-5: multi-variable id with value labels, and list()
* Verifies id(state year) matching, listed ids use the value labels, list()
* default shows 10 rows, list(1) one row, list(0) no listing, listing sorted.
* ==============================================================================
display as text "{hline 70}"
display as text "TEST values-5: multi-variable id, labels, list()"
clear
set obs 12
generate state = cond(_n <= 6, 1, 2)
generate year = 2000 + mod(_n - 1, 6) + 1
label define st 1 "Texas" 2 "Ohio"
label values state st
generate double xr = _n * 10
generate double x = xr + 1
* store the rows in reverse order so the listing must sort them
gsort -state -year
mkpair v5_ref, id(state year)
log using v5_cap10.txt, text replace name(cap)
capture noisily driftcheck values x using v5_ref, id(state year) nostop
* log close clears r(), so keep the results first
local ok = r(N) == 12 & r(outside) == 12 & r(maxdiff) == 1
log close cap
assert `ok' == 1
fcount v5_cap10.txt "Rows that differ (first 10)"
assert r(n) == 1
fcount v5_cap10.txt "Texas 200"
assert r(n) == 6
fcount v5_cap10.txt "Ohio 200"
assert r(n) == 4
* sorted: Texas 2001 is listed before Ohio 2001
mata: s = invtokens(cat("v5_cap10.txt")', char(10)); st_local("ok", strofreal(strpos(s, "Texas 2001") > 0 & strpos(s, "Texas 2001") < strpos(s, "Ohio 2001")))
assert `ok' == 1
log using v5_cap1.txt, text replace name(cap)
capture noisily driftcheck values x using v5_ref, id(state year) nostop list(1)
log close cap
fcount v5_cap1.txt "Texas 2001"
assert r(n) == 1
fcount v5_cap1.txt "Texas 2002"
assert r(n) == 0
fcount v5_cap1.txt "Ohio"
assert r(n) == 0
log using v5_cap0.txt, text replace name(cap)
capture noisily driftcheck values x using v5_ref, id(state year) nostop list(0)
local ok = r(outside) == 12
log close cap
assert `ok' == 1
fcount v5_cap0.txt "Rows that differ"
assert r(n) == 0
* rows within tolerance are never listed
log using v5_capok.txt, text replace name(cap)
capture noisily driftcheck values x using v5_ref, id(state year) tolerance(1)
local ok = r(within) == 12 & _rc == 0
log close cap
assert `ok' == 1
fcount v5_capok.txt "Rows that differ"
assert r(n) == 0

* ==============================================================================
* Test values-6: errors and their return codes
* Verifies 198 (bad tolerance, list, missing id(), unknown option), 459
* (duplicate ids in memory or reference), 601 (no file), 111 (variable or id
* missing in the reference), 109 (string variable on either side), 602
* (saving to an existing file without replace), 2000 (empty reference), and
* that memory is unchanged after each error.
* ==============================================================================
display as text "{hline 70}"
display as text "TEST values-6: errors"
clear
set obs 8
generate id = _n
generate double xr = _n
generate double x = _n
mkpair v6_ref, id(id)
datasignature
local sig `"`r(datasignature)'"'
capture driftcheck values x using v6_ref, id(id) tolerance(-1)
assert _rc == 198
capture driftcheck values x using v6_ref, id(id) list(-1)
assert _rc == 198
capture driftcheck values x using v6_ref
assert _rc == 198
capture driftcheck values x using v6_ref, id(id) bogus
assert _rc == 198
capture driftcheck values x using nosuchfile_ref, id(id)
assert _rc == 601
datasignature
assert `"`r(datasignature)'"' == `"`sig'"'
* duplicate ids in memory
preserve
replace id = 1 in 2
capture driftcheck values x using v6_ref, id(id)
assert _rc == 459
restore
* duplicate ids in the reference (freeze does not require unique ids)
preserve
replace id = 1 in 2
quietly driftcheck freeze using v6_dup, replace
restore
capture driftcheck values x using v6_dup, id(id)
assert _rc == 459
datasignature
assert `"`r(datasignature)'"' == `"`sig'"'
* the variable, or an id variable, is not in the reference
generate double y = x
capture driftcheck values y using v6_ref, id(id)
assert _rc == 111
generate id2 = id
capture driftcheck values x using v6_ref, id(id2)
assert _rc == 111
drop y id2
* a string variable in the reference, and a string variable now
preserve
tostring x, replace force
quietly driftcheck freeze using v6_str, replace
restore
capture driftcheck values x using v6_str, id(id)
assert _rc == 109
preserve
tostring x, replace force
capture driftcheck values x using v6_ref, id(id)
assert _rc == 109
restore
* saving() to a file that exists, without replace
driftcheck values x using v6_ref, id(id) saving(v6_out)
confirm file v6_out.dta
capture driftcheck values x using v6_ref, id(id) saving(v6_out)
assert _rc == 602
driftcheck values x using v6_ref, id(id) saving(v6_out, replace)
datasignature
assert `"`r(datasignature)'"' == `"`sig'"'
* an empty reference: nothing to compare
preserve
drop in 1/l
save v6_empty, replace emptyok
restore
capture driftcheck values x using v6_empty, id(id) allowunsigned
assert _rc == 2000

* ==============================================================================
* Test values-7: unsigned and edited references, allowunsigned
* Verifies an unsigned reference stops with r(9) unless allowunsigned, and an
* edited frozen reference stops with r(9) even with allowunsigned.
* ==============================================================================
display as text "{hline 70}"
display as text "TEST values-7: allowunsigned and edited references"
clear
set obs 15
generate id = _n
generate double xr = sqrt(_n)
generate double x = xr
replace x = xr + 0.5 in 3
mkpair v7_plain, id(id) nofreeze
capture driftcheck values x using v7_plain, id(id) nostop
assert _rc == 9
driftcheck values x using v7_plain, id(id) nostop allowunsigned
assert r(N) == 15 & r(within) == 14 & r(outside) == 1
assert reldif(r(maxdiff), 0.5) < 1e-12
capture driftcheck values x using v7_plain, id(id) allowunsigned
assert _rc == 9
* edit a frozen reference after freezing
preserve
rename x xr
generate double x = xr
mkpair v7_ref, id(id)
restore
driftcheck values x using v7_ref, id(id)
assert r(outside) == 0 & r(within) == 15
preserve
use v7_ref, clear
replace x = 99 in 1
save v7_ref, replace
restore
capture driftcheck values x using v7_ref, id(id) nostop
assert _rc == 9
capture driftcheck values x using v7_ref, id(id) nostop allowunsigned
assert _rc == 9

* ==============================================================================
* Test values-8: variable names that are prefixes of others (varabbrev on)
* Verifies the reference variable and id are matched by exact name: x does
* not match xlong, id does not match idnum, and x vs xlong compare separately.
* ==============================================================================
display as text "{hline 70}"
display as text "TEST values-8: prefix names, varabbrev on"
set varabbrev on
clear
set obs 10
generate id = _n
generate idnum = _n
generate double x = _n
generate double xlong = _n * 2
* reference with xlong and idnum only
preserve
drop x id
quietly driftcheck freeze using v8_a, replace
restore
capture driftcheck values x using v8_a, id(idnum)
assert _rc == 111
capture driftcheck values xlong using v8_a, id(id)
assert _rc == 111
driftcheck values xlong using v8_a, id(idnum)
assert r(within) == 10
* reference with both; now x agrees and xlong drifts
preserve
quietly driftcheck freeze using v8_b, replace
restore
replace xlong = xlong + 1
driftcheck values x using v8_b, id(id)
assert r(within) == 10 & r(outside) == 0
capture driftcheck values xlong using v8_b, id(id)
assert _rc == 9
assert r(outside) == 10
driftcheck values x using v8_b, id(id) saving(v8_out, replace)
preserve
use v8_out, clear
confirm variable x x_ref, exact
capture confirm variable xlong, exact
assert _rc != 0
restore
set varabbrev off

* ==============================================================================
* Test values-9: saving() content, a path with spaces, labels
* Verifies the saved file has id, x, x_ref, difference, status with labels,
* difference = x - x_ref, and one row per id from both sides.
* ==============================================================================
display as text "{hline 70}"
display as text "TEST values-9: saving()"
sysuse auto, clear
keep make price foreign
generate double xr = price
generate double x = price
replace x = price + 1 if foreign == 1
quietly count if foreign == 1
local nfor = r(N)
drop price
* make is a string id; drop two rows now, add one new row
generate byte inref = 1
generate byte innow = !inlist(make, "AMC Concord", "Volvo 260")
set obs `=_N + 1'
replace make = "Brand New" in l
replace x = 5000 in l
replace inref = 0 in l
replace innow = 1 in l
quietly count if foreign == 1 & innow & inref
local nout = r(N)
mkpair "v9 ref", id(make)
driftcheck values x using "v9 ref", id(make) nostop saving("v9 out.dta", replace)
assert r(N) == 74
assert r(outside) == `nout'
assert r(missing) == 2
assert r(new) == 1
assert r(within) == 74 - 2 - `nout'
assert r(maxdiff) == 1
confirm file "v9 out.dta"
preserve
use "v9 out.dta", clear
assert _N == 75
confirm variable make x x_ref difference status, exact
describe, varlist
assert "`r(varlist)'" == "make x x_ref difference status"
assert "`: variable label x_ref'" == "value in the frozen reference"
assert "`: variable label x'" == "value now"
assert "`: variable label difference'" == "now minus reference"
assert difference == x - x_ref if !missing(x, x_ref)
assert missing(difference) if missing(x) | missing(x_ref)
count if status == "outside"
assert r(N) == `nout'
assert status == "missing" if inlist(make, "AMC Concord", "Volvo 260")
assert status == "new row" if make == "Brand New"
assert inlist(status, "within", "outside", "missing", "new row")
restore
* saving() is not written when the command errors before comparing
capture erase v9_none.dta
capture driftcheck values x using "v9 ref", id(make) tolerance(-1) saving(v9_none)
assert _rc == 198
capture confirm file v9_none.dta
assert _rc != 0

* ==============================================================================
* Test values-10: digit checks, heaping and last digits, warn only when now
* fails and the reference passed; alpha()
* Verifies r(p_heap) equals a hand-computed two-sided Fisher exact p, and
* r(p_lastdigit) a hand-computed chi-squared p; the warning count matches
* the rules; new rows do not enter the digit checks.
* ==============================================================================
display as text "{hline 70}"
display as text "TEST values-10: digits(), heaping and final digits"
clear
set obs 40
generate id = _n
* reference: each final digit 0-9 four times (8 of 40 end in 0 or 5)
generate double xr = id + mod(id - 1, 10) / 10
* now: 10 end in 0, 10 in 5, the rest spread (20 of 40 end in 0 or 5)
generate byte dnow = cond(id <= 10, 0, cond(id <= 20, 5, cond(id <= 23, 1, cond(id <= 26, 2, ///
    cond(id <= 29, 3, cond(id <= 32, 4, cond(id <= 34, 6, cond(id <= 36, 7, cond(id <= 38, 8, 9)))))))))
generate double x = id + dnow / 10
drop dnow
mandig, now(x) ref(xr) digits(1) alpha(0.05)
assert r(nd) == 40 & r(hn) == 20 & r(ndr) == 40 & r(hr) == 8
local ph = r(p_heap)
local pl = r(p_last_now)
local plr = r(p_last_ref)
local mw = r(nwarn)
assert `plr' == 1
assert abs(`pl' - chi2tail(9, 23)) < 1e-12
assert `ph' < 0.05 & `pl' < 0.05 & `mw' == 2
assert r(hasben) == 0
* the same Fisher test by tabi, as a second check of the hand calculation
quietly tabi 8 32 \ 20 20, exact
assert abs(r(p_exact) - `ph') < 1e-7
* save the reversed pair for later
preserve
rename (x xr) (xr x)
save v10_rev, replace
restore
generate byte inref = 1
generate byte innow = 1
* 20 new rows that all end in 5: not compared, not in the digit checks
set obs 60
replace id = _n in 41/60
replace x = _n + 0.5 in 41/60
replace inref = 0 in 41/60
replace innow = 1 in 41/60
mkpair v10_ref, id(id)
driftcheck values x using v10_ref, id(id) digits(1) tolerance(1)
assert r(N) == 40 & r(within) == 40 & r(new) == 20
assert abs(r(p_heap) - `ph') < 1e-7
assert abs(r(p_lastdigit) - `pl') < 1e-10
assert missing(r(p_benford))
assert r(warnings) == 2
* alpha() below both p values: no warning
assert `ph' > 0.005 & `pl' > 0.005
driftcheck values x using v10_ref, id(id) digits(1) tolerance(1) alpha(0.005)
assert r(warnings) == 0
assert abs(r(p_heap) - `ph') < 1e-7
* alpha() between them: only the final-digit warning
assert `pl' < 0.008 & `ph' > 0.008
driftcheck values x using v10_ref, id(id) digits(1) tolerance(1) alpha(0.008)
assert r(warnings) == 1
* reversed: the reference was heaped and uneven, now is even; no warning,
* though the heaping p value is the same
use v10_rev, clear
mandig, now(x) ref(xr) digits(1) alpha(0.05)
assert r(nwarn) == 0
assert abs(r(p_heap) - `ph') < 1e-12
mkpair v10_rref, id(id)
driftcheck values x using v10_rref, id(id) digits(1) tolerance(1)
assert r(warnings) == 0
assert abs(r(p_heap) - `ph') < 1e-7
assert r(p_lastdigit) == 1
* both heaped the same way: the reference also fails, so no warning
use v10_rev, clear
replace x = xr
mkpair v10_both, id(id)
driftcheck values x using v10_both, id(id) digits(1)
assert r(warnings) == 0
assert abs(r(p_heap) - 1) < 1e-7
assert abs(r(p_lastdigit) - chi2tail(9, 23)) < 1e-10

* ==============================================================================
* Test values-11: the final-digit test needs 30 values on each side
* Verifies r(p_lastdigit) is missing with 29 rows, or with 30 rows of which
* one is missing now, and present (matching the hand chi-squared) with 30.
* ==============================================================================
display as text "{hline 70}"
display as text "TEST values-11: final-digit test needs n >= 30"
clear
set obs 30
generate id = _n
generate double xr = id + mod(id - 1, 10) / 100
generate double x = id + 0.07
mandig, now(x) ref(xr) digits(2) alpha(0.05)
assert r(haslast) == 1
local pl = r(p_last_now)
assert r(p_last_ref) == 1 & `pl' < 1e-6
local mw = r(nwarn)
local ph = r(p_heap)
save v11_full, replace
mkpair v11_ref, id(id)
driftcheck values x using v11_ref, id(id) digits(2) tolerance(1)
assert abs(r(p_lastdigit) - `pl') < 1e-12
assert abs(r(p_heap) - `ph') < 1e-7
assert r(warnings) == `mw'
assert r(warnings) == 1
* 29 rows on both sides
use v11_full, clear
drop in 30
mkpair v11_29, id(id)
driftcheck values x using v11_29, id(id) digits(2) tolerance(1)
assert missing(r(p_lastdigit))
assert r(warnings) == 0
* 30 rows, one missing now: 29 values now, so no final-digit test
use v11_full, clear
replace x = . in 5
mandig, now(x) ref(xr) digits(2) alpha(0.05)
assert r(haslast) == 0 & r(nd) == 29 & r(ndr) == 30
mkpair v11_m, id(id)
driftcheck values x using v11_m, id(id) digits(2) tolerance(1) nostop
assert missing(r(p_lastdigit))
assert r(missing) == 1

* ==============================================================================
* Test values-12: Benford's law, n >= 50 and two orders of magnitude
* Verifies r(p_benford) equals a hand-computed chi-squared p, warns when the
* first digits now depart and the reference fit; missing with 49 values, with
* less than two orders of magnitude, or with fewer than 50 positive values.
* ==============================================================================
display as text "{hline 70}"
display as text "TEST values-12: Benford"
clear
set obs 60
generate id = _n
* reference: log-uniform over three orders of magnitude, close to Benford
generate double xr = 10^(3 * (id - 0.5) / 60)
* now: every first digit 5 to 9
generate double x = cond(mod(id, 2), 5 + 4 * id / 61, 500 + 7 * id)
mandig, now(x) ref(xr) digits(2) alpha(0.05)
assert r(hasben) == 1
local pb = r(p_ben_now)
assert r(p_ben_ref) >= 0.05 & `pb' < 0.05
local mw = r(nwarn)
save v12_full, replace
mkpair v12_ref, id(id)
driftcheck values x using v12_ref, id(id) digits(2) tolerance(1e6)
assert abs(r(p_benford) - `pb') < 1e-10
assert r(warnings) == `mw'
assert r(warnings) >= 1
assert r(outside) == 0
* 50 values: still tested
use v12_full, clear
keep if id <= 50
mandig, now(x) ref(xr) digits(2) alpha(0.05)
assert r(hasben) == 1
local pb = r(p_ben_now)
mkpair v12_50, id(id)
driftcheck values x using v12_50, id(id) digits(2) tolerance(1e6)
assert abs(r(p_benford) - `pb') < 1e-10
* 49 values: not tested
use v12_full, clear
keep if id <= 49
mkpair v12_49, id(id)
driftcheck values x using v12_49, id(id) digits(2) tolerance(1e6)
assert missing(r(p_benford))
* the reference spans less than two orders of magnitude: not tested
use v12_full, clear
replace xr = 10^(1.9 * (id - 0.5) / 60)
mandig, now(x) ref(xr) digits(2) alpha(0.05)
assert r(hasben) == 0
mkpair v12_narrow, id(id)
driftcheck values x using v12_narrow, id(id) digits(2) tolerance(1e6)
assert missing(r(p_benford))
* 60 rows but only 45 positive on each side: not tested
use v12_full, clear
replace x = 0 in 1/15
replace xr = -1 in 1/15
mkpair v12_pos, id(id)
driftcheck values x using v12_pos, id(id) digits(2) tolerance(1e6)
assert missing(r(p_benford))
* a reference that also departs from Benford: no Benford warning
use v12_full, clear
replace xr = x
mandig, now(x) ref(xr) digits(2) alpha(0.05)
assert r(p_ben_ref) < 0.05
local mw = r(nwarn)
mkpair v12_bothbad, id(id)
driftcheck values x using v12_bothbad, id(id) digits(2)
assert r(warnings) == `mw'
assert r(warnings) == 0

* ==============================================================================
* Test values-13: digit edge cases: one final digit, all 0 or 5, digits(0)
* Verifies no warning and no error when every value ends in the same digit
* on both sides (Fisher's p is 1 or missing for a one-column table), and
* digits(0) uses the units digit, matching the hand calculation.
* ==============================================================================
display as text "{hline 70}"
display as text "TEST values-13: digit edge cases"
clear
set obs 40
generate id = _n
generate double xr = id + 0.3
generate double x = xr
mkpair v13_three, id(id)
driftcheck values x using v13_three, id(id) digits(1)
assert r(warnings) == 0
assert missing(r(p_heap)) | abs(r(p_heap) - 1) < 1e-7
assert r(p_lastdigit) < 1e-10
clear
set obs 40
generate id = _n
generate double xr = id + 0.5
generate double x = xr
mkpair v13_five, id(id)
driftcheck values x using v13_five, id(id) digits(1)
assert r(warnings) == 0
assert missing(r(p_heap)) | abs(r(p_heap) - 1) < 1e-7
* digits(0): the units digit; now rounded to multiples of 5
clear
set obs 40
generate id = _n
generate double xr = 100 + id
generate double x = 5 * round(xr / 5)
mandig, now(x) ref(xr) digits(0) alpha(0.05)
assert r(hn) == 40 & r(hr) == 8
local ph = r(p_heap)
local pl = r(p_last_now)
local mw = r(nwarn)
mkpair v13_d0, id(id)
driftcheck values x using v13_d0, id(id) digits(0) tolerance(1)
assert abs(r(p_heap) - `ph') < 1e-7
assert abs(r(p_lastdigit) - `pl') < 1e-10
assert r(warnings) == `mw'
assert r(warnings) == 2

* ==============================================================================
* Test values-14: setting options compared with the reference
* Verifies llm(), fingerprint(), temperature(), seed(), prompt() (a file's
* hash, or the text's hash) each add one warning when they differ from the
* frozen settings, none when they match or are not given; a warning alone
* does not stop.
* ==============================================================================
display as text "{hline 70}"
display as text "TEST values-14: setting options"
tempname fh
file open `fh' using "v14 prompt.txt", write text replace
file write `fh' "Classify each note by its main barrier." _n
file close `fh'
clear
set obs 12
generate id = _n
generate double x = _n / 4
preserve
quietly driftcheck freeze using v14_ref, replace llm("gpt-4o-2024-08-06") fingerprint("fp_abc") ///
    temperature("0") seed("42") prompt("v14 prompt.txt")
restore
driftcheck values x using v14_ref, id(id) llm("gpt-4o-2024-08-06") fingerprint("fp_abc") ///
    temperature("0") seed("42") prompt("v14 prompt.txt")
assert r(warnings) == 0
driftcheck values x using v14_ref, id(id)
assert r(warnings) == 0
driftcheck values x using v14_ref, id(id) llm("gpt-4o-2024-11-20")
assert r(warnings) == 1
driftcheck values x using v14_ref, id(id) fingerprint("fp_xyz")
assert r(warnings) == 1
driftcheck values x using v14_ref, id(id) temperature("0.7")
assert r(warnings) == 1
driftcheck values x using v14_ref, id(id) seed("43")
assert r(warnings) == 1
log using v14_cap.txt, text replace name(cap)
driftcheck values x using v14_ref, id(id) llm("other") fingerprint("fp_xyz") ///
    temperature("1") seed("7") prompt("a different prompt")
local ok = r(warnings) == 5 & r(within) == 12
log close cap
assert `ok' == 1
fcount v14_cap.txt "warning: llm was gpt-4o-2024-08-06"
assert r(n) == 1
fcount v14_cap.txt "prompt hash"
assert r(n) == 1
* edit the prompt file: its hash changes
file open `fh' using "v14 prompt.txt", write text replace
file write `fh' "Classify each note by its main barriers." _n
file close `fh'
driftcheck values x using v14_ref, id(id) prompt("v14 prompt.txt")
assert r(warnings) == 1
* a prompt given as text, not a file
preserve
quietly driftcheck freeze using v14_txt, replace prompt("Classify the barrier")
restore
driftcheck values x using v14_txt, id(id) prompt("Classify the barrier")
assert r(warnings) == 0
driftcheck values x using v14_txt, id(id) prompt("Classify the barriers")
assert r(warnings) == 1
* the stored prompt hash is the SHA-256 of the text
preserve
use v14_txt, clear
local stored : char _dta[driftcheck_prompt]
restore
python: import hashlib; from sfi import Macro; Macro.setLocal("myhash", hashlib.sha256("Classify the barrier".encode("utf-8")).hexdigest())
assert `"`stored'"' == `"`myhash'"'
* warnings add to digit warnings in r(warnings)
* (v10_ref holds the reference values; compare them with themselves)
use v10_ref, clear
driftcheck values x using v10_ref, id(id) digits(1) llm("m")
assert r(warnings) == 0

* ==============================================================================
* Test values-15: log() writes a hash-chained ledger line for each check
* Verifies one line per run (pass, warn, stop, and nostop drift), fields
* check, reference, llm, fingerprint, n, maxdiff, status, detail, and the
* SHA-256 chain recomputed in Python; an edited line breaks the chain.
* ==============================================================================
display as text "{hline 70}"
display as text "TEST values-15: log()"
global dclog "$dcw/v15 ledger.txt"
capture erase "$dclog"
clear
set obs 10
generate id = _n
generate double xr = _n
generate double x = xr
replace x = xr + 0.5 in 2
preserve
keep id xr
rename xr x
quietly driftcheck freeze using v15_ref, replace llm("m0")
restore
drop xr
preserve
replace x = 2 in 2
driftcheck values x using v15_ref, id(id) log("$dclog")
driftcheck values x using v15_ref, id(id) log("$dclog") llm("m1") fingerprint("fpq")
restore
capture driftcheck values x using v15_ref, id(id) log("$dclog")
assert _rc == 9
driftcheck values x using v15_ref, id(id) log("$dclog") nostop
confirm file "$dclog"
python:
import hashlib
from sfi import Macro, Scalar
fn = Macro.getGlobal("dclog")
ok = 1
prev = "start"
n = 0
rows = []
with open(fn, encoding="utf-8") as f:
    for line in f:
        line = line.rstrip("\n")
        if line == "" or line.startswith("#"):
            continue
        fl = line.split("\t")
        n += 1
        body = "\t".join(fl[:-1])
        if hashlib.sha256(body.encode("utf-8")).hexdigest() != fl[-1]:
            ok = 0
        if fl[-2] != prev or fl[0] != str(n) or len(fl) != 12:
            ok = 0
        prev = fl[-1]
        rows.append(fl)
Scalar.setValue("dc_chain_ok", ok)
Scalar.setValue("dc_n", n)
Macro.setGlobal("dc_check", "|".join(r[2] for r in rows))
Macro.setGlobal("dc_refs", "|".join(r[3] for r in rows))
Macro.setGlobal("dc_llm", "|".join(r[4] + "," + r[5] for r in rows))
Macro.setGlobal("dc_n", "|".join(r[6] for r in rows))
Macro.setGlobal("dc_stat", "|".join(r[7] for r in rows))
Macro.setGlobal("dc_status", "|".join(r[8] for r in rows))
Macro.setGlobal("dc_detail", "|".join(r[9] for r in rows))
end
assert dc_chain_ok == 1
assert dc_n == 4
assert "$dc_check" == "values x|values x|values x|values x"
assert "$dc_refs" == "v15_ref.dta|v15_ref.dta|v15_ref.dta|v15_ref.dta"
assert "$dc_llm" == ",|m1,fpq|,|,"
assert "$dc_n" == "10|10|10|10"
assert "$dc_stat" == "maxdiff=0|maxdiff=0|maxdiff=.5|maxdiff=.5"
assert "$dc_status" == "pass|warn|stop|stop"
assert "$dc_detail" == "outside=0 missing=0 warnings=0|outside=0 missing=0 warnings=1|outside=1 missing=0 warnings=0|outside=1 missing=0 warnings=0"
* the package's own verifier agrees
driftcheck verifylog using "$dclog"
assert r(N) == 4 & r(broken) == 0
* an edited line breaks the chain, by the same Python check
python:
fn = Macro.getGlobal("dclog")
lines = open(fn, encoding="utf-8").read().split("\n")
idx = [i for i, l in enumerate(lines) if l and not l.startswith("#")]
lines[idx[1]] = lines[idx[1]].replace("warnings=1", "warnings=0")
open(fn + ".edited", "w", encoding="utf-8").write("\n".join(lines))
ok = 1
prev = "start"
for line in lines:
    if line == "" or line.startswith("#"):
        continue
    fl = line.split("\t")
    if hashlib.sha256("\t".join(fl[:-1]).encode("utf-8")).hexdigest() != fl[-1] or fl[-2] != prev:
        ok = 0
    prev = fl[-1]
Scalar.setValue("dc_chain_ok", ok)
end
assert dc_chain_ok == 0
capture driftcheck verifylog using "$dclog.edited"
assert _rc == 9
assert r(broken) == 2

* ==============================================================================
* Test values-16: real data, nlsw88 with a numeric id and a value label
* Verifies counts against a hand count: mean wage by occupation, one group
* shifted beyond the tolerance and one within it.
* ==============================================================================
display as text "{hline 70}"
display as text "TEST values-16: nlsw88 by occupation"
sysuse nlsw88, clear
drop if missing(occupation)
collapse (mean) wage, by(occupation)
quietly driftcheck freeze using v16_ref, replace
quietly count
local n = r(N)
replace wage = wage + 0.01 if occupation == 1
replace wage = wage * (1 + 1e-8) if occupation == 2
log using v16_cap.txt, text replace name(cap)
capture noisily driftcheck values wage using v16_ref, id(occupation)
local ok = _rc == 9 & r(N) == `n' & r(outside) == 1 & r(within) == `n' - 1 & abs(r(maxdiff) - 0.01) < 1e-5
log close cap
assert `ok' == 1
local lab1 : label (occupation) 1
fcount v16_cap.txt "`lab1'"
assert r(n) >= 1
fcount v16_cap.txt "1 of `n' values drifted"
assert r(n) == 1

* ==============================================================================
* Test values-17: more error paths and their return codes
* Verifies 100 (no using), 101 (if not allowed), 103 (two variables), 111
* (variable or id() not in memory), 198 (non-integer list() or digits(), text
* in tolerance()), 106 (id string now, numeric in the reference), 459
* (missing id in memory or in the reference), 603 (log() folder missing,
* after the results are returned), and memory unchanged after each.
* ==============================================================================
display as text "{hline 70}"
display as text "TEST values-17: more errors"
clear
set obs 6
generate id = _n
generate double xr = _n
generate double x = _n
mkpair v17_ref, id(id)
datasignature
local sig `"`r(datasignature)'"'
capture driftcheck values x, id(id)
assert _rc == 100
capture driftcheck values x if id > 1 using v17_ref, id(id)
assert _rc == 101
capture driftcheck values x id using v17_ref, id(id)
assert _rc == 103
capture driftcheck values nosuch using v17_ref, id(id)
assert _rc == 111
capture driftcheck values x using v17_ref, id(nosuch)
assert _rc == 111
capture driftcheck values x using v17_ref, id(id) list(2.5)
assert _rc == 198
capture driftcheck values x using v17_ref, id(id) digits(1.5)
assert _rc == 198
capture driftcheck values x using v17_ref, id(id) tolerance(abc)
assert _rc == 198
datasignature
assert `"`r(datasignature)'"' == `"`sig'"'
* the id is a string now and numeric in the reference
preserve
tostring id, replace
datasignature
local sigs `"`r(datasignature)'"'
capture driftcheck values x using v17_ref, id(id)
assert _rc == 106
datasignature
assert `"`r(datasignature)'"' == `"`sigs'"'
restore
* a missing id in memory, then in the reference
preserve
replace id = . in 2
capture driftcheck values x using v17_ref, id(id)
assert _rc == 459
restore
preserve
replace id = . in 2
quietly driftcheck freeze using v17_mid, replace
restore
capture driftcheck values x using v17_mid, id(id)
assert _rc == 459
datasignature
assert `"`r(datasignature)'"' == `"`sig'"'
* log() into a folder that does not exist: the comparison runs, results are
* returned, then the ledger write fails with r(603)
capture driftcheck values x using v17_ref, id(id) log("nosuchdir_v17/ledger.txt")
assert _rc == 603
assert r(N) == 6 & r(within) == 6 & r(outside) == 0
datasignature
assert `"`r(datasignature)'"' == `"`sig'"'

* ==============================================================================
* Test values-18: the screen report, line by line
* Verifies the listing: header, missing-now rows listed with the reference
* value, rows sorted by id, list(100) shows only the 3+1 rows that differ, a
* long string id abbreviated to 22 characters, a large numeric id printed in
* full, an unlabeled value of a labeled id printed as its number, new rows
* never listed; the summary lines (new rows, largest difference) shown only
* when they apply; the stop, nostop, and all-match closing lines; the
* reference line (signed, unsigned, edited) and its note.
* ==============================================================================
display as text "{hline 70}"
display as text "TEST values-18: screen report"
set linesize 120
clear
input str30 id double xr double x
"abcdefghijklmnopqrstuvwxyz0123" 1 4
"keep1" 5 5
"m1" 3 .
"o2" 4 7
"o3" -1 -1.5
end
preserve
keep id xr
rename xr x
quietly driftcheck freeze using v18_ref, replace note("frozen for test 18")
restore
drop xr
local long "abcdefghijklmnopqrstuvwxyz0123"
local short = abbrev("`long'", 22)
assert "`short'" != "`long'" & strlen("`short'") == 22
* the expected listing lines, built by hand: id left-justified in 22 columns,
* then reference, now, difference right-justified in 12 columns each, with a
* space before each (so a number that fills its 12 columns cannot run into
* the one before it)
capture program drop v18line
program define v18line, rclass
    args id r n d
    local sp "                                  "
    local l = "  " + substr("`id'" + "`sp'", 1, 22)
    foreach v in r n d {
        local l = "`l'" + " " + substr("`sp'" + "``v''", -12, .)
    }
    return local line "`l'"
end
v18line m1 3 . .
local Lm1 `"`r(line)'"'
v18line o2 4 7 3
local Lo2 `"`r(line)'"'
v18line o3 -1 -1.5 -.5
local Lo3 `"`r(line)'"'
v18line "`short'" 1 4 3
local Llong `"`r(line)'"'
v18line id reference now difference
local Lhead `"`r(line)'"'
log using v18_cap.txt, text replace name(cap)
capture noisily driftcheck values x using v18_ref, id(id) list(100)
local ok = _rc == 9 & r(N) == 5 & r(outside) == 3 & r(missing) == 1 & r(within) == 1 & r(maxdiff) == 3
log close cap
assert `ok' == 1
fcount v18_cap.txt "Rows that differ (first 100):"
assert r(n) == 1
foreach L in Lhead Lm1 Lo2 Lo3 Llong {
    fcount v18_cap.txt "``L''"
    assert r(n) == 1
}
fcount v18_cap.txt "`long'"
assert r(n) == 0
fcount v18_cap.txt "keep1"
assert r(n) == 0
* sorted by id: the long id, m1, o2, o3
mata: s = invtokens(cat("v18_cap.txt")', char(10)); st_local("ok", strofreal(strpos(s, st_local("Llong")) < strpos(s, st_local("Lm1")) & strpos(s, st_local("Lm1")) < strpos(s, st_local("Lo2")) & strpos(s, st_local("Lo2")) < strpos(s, st_local("Lo3"))))
assert `ok' == 1
fcount v18_cap.txt "driftcheck stops: 4 of 5 values drifted from the reference"
assert r(n) == 1
fcount v18_cap.txt "Reference: v18_ref.dta, unchanged since it was frozen"
assert r(n) == 1
fcount v18_cap.txt "  note: frozen for test 18"
assert r(n) == 1
fcount v18_cap.txt "largest difference:"
assert r(n) == 1
fcount v18_cap.txt "new rows:"
assert r(n) == 0
fcount v18_cap.txt "Values compared: 5 rows on id, tolerance"
assert r(n) == 1
* nostop: the closing line says so, and the run returns 0
log using v18_cap2.txt, text replace name(cap)
capture noisily driftcheck values x using v18_ref, id(id) nostop
local ok = _rc == 0 & r(outside) == 3
log close cap
assert `ok' == 1
fcount v18_cap2.txt "4 of 5 values drifted; not stopping (nostop)"
assert r(n) == 1
fcount v18_cap2.txt "driftcheck stops"
assert r(n) == 0
fcount v18_cap2.txt "Rows that differ (first 10):"
assert r(n) == 1
* every value missing now, plus one new row: no largest difference line,
* a new-rows line with the count, and the new row is not listed
replace x = .
set obs 6
replace id = "zznewrow" in 6
replace x = 1 in 6
log using v18_cap3.txt, text replace name(cap)
capture noisily driftcheck values x using v18_ref, id(id) nostop
local ok = _rc == 0 & r(new) == 1 & r(missing) == 5 & missing(r(maxdiff))
log close cap
assert `ok' == 1
fcount v18_cap3.txt "largest difference:"
assert r(n) == 0
local Lnew = "  new rows:          " + "     1" + "  (not in the reference; not compared)"
fcount v18_cap3.txt "`Lnew'"
assert r(n) == 1
fcount v18_cap3.txt "zznewrow"
assert r(n) == 0
* all match: the closing line
clear
set obs 6
generate id = _n
generate double x = _n
log using v18_cap4.txt, text replace name(cap)
capture noisily driftcheck values x using v17_ref, id(id)
local ok = _rc == 0 & r(within) == 6
log close cap
assert `ok' == 1
fcount v18_cap4.txt "All 6 values match the reference within tolerance."
assert r(n) == 1
fcount v18_cap4.txt "Rows that differ"
assert r(n) == 0
* unsigned (allowunsigned) and edited references, as reported
preserve
save v18_plain, replace
restore
log using v18_cap5.txt, text replace name(cap)
capture noisily driftcheck values x using v18_plain, id(id) allowunsigned
local ok = _rc == 0
log close cap
assert `ok' == 1
fcount v18_cap5.txt "Reference: v18_plain.dta, not signed, so edits cannot be detected"
assert r(n) == 1
preserve
quietly driftcheck freeze using v18_ed, replace
use v18_ed, clear
replace x = 50 in 1
save v18_ed, replace
restore
log using v18_cap6.txt, text replace name(cap)
capture noisily driftcheck values x using v18_ed, id(id) allowunsigned
local ok = _rc == 9
log close cap
assert `ok' == 1
fcount v18_cap6.txt "Reference: v18_ed.dta has changed since it was frozen"
assert r(n) == 1
fcount v18_cap6.txt "the frozen reference was edited after it was frozen"
assert r(n) == 1
* numeric id: a large value printed in full, an unlabeled value as its
* number, a labeled value as its label
clear
input double id double xr double x
123456789 1 2
5 1 3
7 1 4
8 1 1
end
label define v18id 5 "five" 8 "eight"
label values id v18id
mkpair v18_num, id(id)
v18line 123456789 1 2 1
local L1 `"`r(line)'"'
v18line five 1 3 2
local L5 `"`r(line)'"'
v18line 7 1 4 3
local L7 `"`r(line)'"'
log using v18_cap7.txt, text replace name(cap)
capture noisily driftcheck values x using v18_num, id(id) nostop
local ok = _rc == 0 & r(outside) == 3 & r(within) == 1
log close cap
assert `ok' == 1
foreach L in L1 L5 L7 {
    fcount v18_cap7.txt "``L''"
    assert r(n) == 1
}
fcount v18_cap7.txt "eight"
assert r(n) == 0
set linesize 79

* ==============================================================================
* Test values-19: saving() and log() on the stop path, float storage
* Verifies saving() is written even when the run stops with r(9), with one
* row per id from both sides and the right statuses; the same run writes a
* "stop" ledger line; a float variable now against a double reference gives
* the statuses of the formula computed by hand in double precision.
* ==============================================================================
display as text "{hline 70}"
display as text "TEST values-19: saving() and log() when stopping, float values"
clear
set obs 9
generate id = _n
generate double xr = _n * 2
generate double x = xr
replace x = xr + 1 in 3
generate byte inref = _n <= 8
generate byte innow = _n != 5
mkpair v19_ref, id(id)
capture erase v19_out.dta
capture erase "v19 ledger.txt"
capture driftcheck values x using v19_ref, id(id) saving(v19_out) log("v19 ledger.txt")
assert _rc == 9
assert r(N) == 8 & r(within) == 6 & r(outside) == 1 & r(missing) == 1 & r(new) == 1 & r(maxdiff) == 1
confirm file v19_out.dta
preserve
use v19_out, clear
assert _N == 9
assert status == cond(id == 3, "outside", cond(id == 5, "missing", cond(id == 9, "new row", "within")))
assert difference == 1 if id == 3
assert x_ref == 2 * id if id <= 8
assert missing(x_ref) if id == 9
restore
confirm file "v19 ledger.txt"
fcount "v19 ledger.txt" "`=char(9)'stop`=char(9)'outside=1 missing=1 warnings=0`=char(9)'"
assert r(n) == 1
fcount "v19 ledger.txt" "`=char(9)'values x`=char(9)'v19_ref.dta`=char(9)'"
assert r(n) == 1
fcount "v19 ledger.txt" "`=char(9)'8`=char(9)'maxdiff=1`=char(9)'"
assert r(n) == 1
* float now against a double reference: halves are exact in float, tenths not
clear
set obs 20
generate id = _n
generate double xr = 1000 + _n / 10
generate float x = xr
generate byte hand = abs(x - xr) <= 1e-9 * max(1, abs(xr))
quietly count if hand
local nh = r(N)
assert `nh' == 4
quietly count if abs(x - xr) <= 1e-6 * max(1, abs(xr))
assert r(N) == 20
drop hand
mkpair v19_f, id(id)
driftcheck values x using v19_f, id(id) tolerance(1e-9) nostop
assert r(within) == `nh' & r(outside) == 20 - `nh'
driftcheck values x using v19_f, id(id)
assert r(within) == 20

* ==============================================================================
* Test values-20: setting options when only one side has them
* Verifies no warning when the reference stored no settings, or stored only
* some; one warning per setting that differs where both sides have it.
* ==============================================================================
display as text "{hline 70}"
display as text "TEST values-20: setting options, one side only"
clear
set obs 6
generate id = _n
generate double x = _n
driftcheck values x using v17_ref, id(id) llm("m") fingerprint("f") temperature("0") seed("1") prompt("p")
assert r(warnings) == 0 & r(within) == 6
preserve
quietly driftcheck freeze using v20_ref, replace llm("m1") seed("9")
restore
driftcheck values x using v20_ref, id(id) llm("m1") fingerprint("f") temperature("0.5") prompt("p")
assert r(warnings) == 0
driftcheck values x using v20_ref, id(id) llm("m2") seed("10") fingerprint("f")
assert r(warnings) == 2
driftcheck values x using v20_ref, id(id) seed("9")
assert r(warnings) == 0

* ==============================================================================
* Test values-21: more digit-check cases
* Verifies negative values use their absolute value (p values match the hand
* calculation, Benford skipped); a float variable matches the hand
* calculation; every value missing now gives no digit p values and no error;
* digits(-1) given explicitly is the same as no digits(); alpha(1) warns
* whenever p < 1 under the warn-only-when-reference-passed rule.
* ==============================================================================
display as text "{hline 70}"
display as text "TEST values-21: digit checks, more cases"
* negative values: the values-10 data, negated
use v10_rev, clear
rename (x xr) (xr x)
replace x = -x
replace xr = -xr
mandig, now(x) ref(xr) digits(1) alpha(0.05)
local ph = r(p_heap)
local pl = r(p_last_now)
local mw = r(nwarn)
assert `mw' == 2
mkpair v21_neg, id(id)
driftcheck values x using v21_neg, id(id) digits(1) tolerance(1)
assert abs(r(p_heap) - `ph') < 1e-7
assert abs(r(p_lastdigit) - `pl') < 1e-10
assert missing(r(p_benford))
assert r(warnings) == `mw'
* alpha(1): every p below 1 counts, by the same rules
use v10_rev, clear
rename (x xr) (xr x)
mandig, now(x) ref(xr) digits(1) alpha(1)
local mw1 = r(nwarn)
mkpair v21_a1, id(id)
driftcheck values x using v21_a1, id(id) digits(1) alpha(1) tolerance(1)
assert r(warnings) == `mw1'
assert r(warnings) == 2
* float values with two decimals
clear
set obs 45
generate id = _n
generate float xr = id + mod(id * 7, 100) / 100
generate float x = id + 5 * round(mod(id * 7, 100) / 500, 0.01)
mandig, now(x) ref(xr) digits(2) alpha(0.05)
local ph = r(p_heap)
local pl = r(p_last_now)
local mw = r(nwarn)
mkpair v21_flt, id(id)
driftcheck values x using v21_flt, id(id) digits(2) tolerance(1)
assert abs(r(p_heap) - `ph') < 1e-7
assert abs(r(p_lastdigit) - `pl') < 1e-10
assert r(warnings) == `mw'
* every value missing now: no digit p values, no warning, no error
replace x = .
driftcheck values x using v21_flt, id(id) digits(2) nostop
assert r(missing) == 45
assert missing(r(p_heap)) & missing(r(p_lastdigit)) & missing(r(p_benford))
assert r(warnings) == 0
* digits(-1) given explicitly: no digit checks
use v10_ref, clear
driftcheck values x using v10_ref, id(id) digits(-1)
assert missing(r(p_heap)) & missing(r(p_lastdigit)) & missing(r(p_benford))
assert r(warnings) == 0

* ==============================================================================
* Test values-22: Benford's law with exact decimals and powers of ten
* Verifies r(p_benford) equals the hand chi-squared p, where first digits are
* read from scientific notation, for values such as 0.3, 0.6, 0.7 and 1000.
* ==============================================================================
display as text "{hline 70}"
display as text "TEST values-22: Benford, exact decimals and powers of ten"
* the first digits themselves: 0.3 starts with 3, 1000 with 1
assert substr(string(0.3, "%21.15e"), 1, 1) == "3"
assert substr(string(1000, "%21.15e"), 1, 1) == "1"
clear
set obs 60
generate id = _n
generate double xr = 10^(3 * (id - 0.5) / 60)
generate byte k = mod(id - 1, 9) + 1
generate byte s = mod(floor((id - 1) / 9), 3)
generate double x = cond(s == 0, k / 10, cond(s == 1, k, k * 100))
replace x = 1000 if k == 1 & s == 2
drop k s
mandig, now(x) ref(xr) digits(2) alpha(0.05)
assert r(hasben) == 1
local pb = r(p_ben_now)
local pbr = r(p_ben_ref)
mkpair v22_ref, id(id)
driftcheck values x using v22_ref, id(id) digits(2) tolerance(1e6)
* BUG: Benford first digit is wrong for values like 0.3, 0.6, 0.7 and 1000
* (floor(x / 10^floor(log10(x))) gives 2, 5, 6 and 10), so r(p_benford) is off
assert abs(r(p_benford) - `pb') < 1e-10

* ==============================================================================
* Test values-23: saving() when a name collides with the saved columns
* Verifies saving() works when the variable, or an id, is named status or
* difference, and when the variable name is 29 or more characters long (so
* <name>_ref would exceed 32 characters).
* ==============================================================================
display as text "{hline 70}"
display as text "TEST values-23: saving() name collisions"
clear
set obs 5
generate id = _n
generate double status = _n
preserve
quietly driftcheck freeze using v23_a, replace
restore
capture erase v23_a_out.dta
capture driftcheck values status using v23_a, id(id) saving(v23_a_out, replace)
* BUG: saving() fails with r(110) when the variable is named status
assert _rc == 0
confirm file v23_a_out.dta
rename status difference
preserve
quietly driftcheck freeze using v23_b, replace
restore
capture driftcheck values difference using v23_b, id(id) saving(v23_b_out, replace)
* BUG: saving() fails with r(110) when the variable is named difference
assert _rc == 0
confirm file v23_b_out.dta
rename (difference id) (x status)
preserve
quietly driftcheck freeze using v23_c, replace
restore
capture driftcheck values x using v23_c, id(status) saving(v23_c_out, replace)
* BUG: saving() fails with r(110) when an id variable is named status
assert _rc == 0
confirm file v23_c_out.dta
rename (x status) (abcdefghijabcdefghijabcdefghi id)
preserve
quietly driftcheck freeze using v23_d, replace
restore
capture driftcheck values abcdefghijabcdefghijabcdefghi using v23_d, id(id) saving(v23_d_out, replace)
* BUG: saving() fails with r(198) when the variable name has 29+ characters
assert _rc == 0
confirm file v23_d_out.dta

display as result "BATTERY values PASSED"
