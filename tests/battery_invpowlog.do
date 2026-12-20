* ==============================================================================
* battery_invpowlog.do: verification battery for driftcheck invariance,
* driftcheck power, and the hash-chained log (log() + driftcheck verifylog)
* Tests invariance (every option: id, variant, minagree, list, level, nostop,
* log; the share invariant and its Wilson interval checked against cii and the
* Wilson formula; the list of wording-dependent items; string, numeric,
* labeled, and multi-variable ids; unbalanced wordings; missing answers; error
* codes), power (n, p0, drop, alpha, power, maxn; the zero-change bound
* 1 - alpha^(1/n) checked against cii exact; the rows-needed answer checked by
* brute force in Stata with binomial() and binomialtail() and in Python with
* exact binomial sums; error codes), and the log (lines from labels, values,
* file, and invariance, the chain recomputed in Python with hashlib, and
* verifylog on intact, edited, deleted, reordered, and missing ledgers).
* Run from any scratch directory:
*   stata-mp -b do battery_invpowlog.do "<package folder>"
* Judge by the log: it ends with "BATTERY invpowlog PASSED", and it has no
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
set linesize 200
set varabbrev off
adopath ++ "$pkgroot"
which driftcheck

* a scratch folder for the files the tests write
tempfile tf
global dcw "`tf'_invpowlog"
mkdir "$dcw"
cd "$dcw"

* --- helpers -------------------------------------------------------------------
* _hasline file "text": r(found) = 1 if any line of file contains text;
* r(count) = number of lines that contain it
capture program drop _hasline
program define _hasline, rclass
    args fn pat
    mata: st_local("f", strofreal(sum(strpos(cat(st_local("fn")), st_local("pat")) :> 0)))
    return scalar count = `f'
    return scalar found = `f' > 0
end
* _cap "command": run a command with its output copied to cap.log;
* $caprc = its return code; the command's own r() results are left in place
capture program drop _cap
program define _cap
    args cmd
    capture log close _cap
    quietly log using cap.log, text replace name(_cap)
    capture noisily `cmd'
    global caprc = _rc
    tempname hold
    _return hold `hold'
    quietly log close _cap
    _return restore `hold'
end
* _wilson N k level: r(lb), r(ub) from the Wilson score formula, by hand
capture program drop _wilson
program define _wilson, rclass
    args N k level
    local z = invnormal(1 - (1 - `level'/100)/2)
    local p = `k'/`N'
    local c = (`p' + `z'^2/(2*`N')) / (1 + `z'^2/`N')
    local h = (`z'/(1 + `z'^2/`N')) * sqrt(`p'*(1-`p')/`N' + `z'^2/(4*`N'^2))
    return scalar lb = max(0, `c' - `h')
    return scalar ub = min(1, `c' + `h')
end
* _cistr N k level: r(s) = the CI text invariance prints, built from cii
capture program drop _cistr
program define _cistr, rclass
    args N k level
    quietly cii proportions `N' `k', wilson level(`level')
    local lb = r(lb)
    local ub = r(ub)
    _wilson `N' `k' `level'
    assert abs(r(lb) - `lb') < 1e-10
    assert abs(r(ub) - `ub') < 1e-10
    local share = `k'/`N'
    return local s = strtrim(string(100*`share', "%5.1f")) + "%; CI " + ///
        strtrim(string(100*`lb', "%5.1f")) + " to " + strtrim(string(100*`ub', "%5.1f")) + "%)"
end

* Python helpers: exact binomial brute force for power, and the ledger chain
python:
import hashlib, math
from sfi import Macro

def _dc_cdf(k, x, p):
    return sum(math.comb(k, j) * p**j * (1 - p)**(k - j) for j in range(x + 1))

def _dc_need(p0, drop, alpha, power, maxn):
    p1 = p0 - drop
    for k in range(5, maxn + 1):
        crit = -1
        for x in range(k + 1):
            if _dc_cdf(k, x, p0) <= alpha:
                crit = x
            else:
                break
        if crit >= 0:
            pw = _dc_cdf(k, crit, p1)
            if pw >= power:
                return k, pw
    return None, None

def _dc_power():
    p0 = float(Macro.getLocal("p0")); drop = float(Macro.getLocal("drop"))
    alpha = float(Macro.getLocal("alpha")); power = float(Macro.getLocal("power"))
    maxn = int(Macro.getLocal("maxn"))
    k, pw = _dc_need(p0, drop, alpha, power, maxn)
    Macro.setLocal("py_n", "." if k is None else str(k))
    Macro.setLocal("py_pw", "." if pw is None else repr(pw))

def _dc_chain():
    # recompute the chain of a driftcheck log independently of the ado
    fn = Macro.getLocal("fn")
    with open(fn, "r", encoding="utf-8") as f:
        lines = [l.rstrip("\n") for l in f]
    head = [l for l in lines if l.startswith("#")]
    body = [l for l in lines if l and not l.startswith("#")]
    prev = "start"
    ok = 1
    bad = 0
    checks = []
    status = []
    nfield = set()
    for i, l in enumerate(body, 1):
        fl = l.split("\t")
        nfield.add(len(fl))
        h = hashlib.sha256("\t".join(fl[:-1]).encode("utf-8")).hexdigest()
        if fl[-2] != prev or h != fl[-1] or fl[0] != str(i):
            ok = 0
            if not bad:
                bad = i
        prev = fl[-1]
        checks.append(fl[2])
        status.append(fl[8])
    Macro.setLocal("py_ok", str(ok))
    Macro.setLocal("py_bad", str(bad))
    Macro.setLocal("py_n", str(len(body)))
    Macro.setLocal("py_nhead", str(len(head)))
    Macro.setLocal("py_nfield", " ".join(str(x) for x in sorted(nfield)))
    Macro.setLocal("py_checks", "|".join(checks))
    Macro.setLocal("py_status", " ".join(status))
    Macro.setLocal("py_last", prev)

def _dc_tamper():
    # write fout from fin after one change to the entry lines:
    # how = edit k (change one character), del k, swap k (k and k+1),
    # rechain (edit entry k and recompute every hash after it), blank, headedit
    fin = Macro.getLocal("fin"); fout = Macro.getLocal("fout")
    how = Macro.getLocal("how"); k = int(Macro.getLocal("k") or 0)
    with open(fin, "r", encoding="utf-8") as f:
        lines = [l.rstrip("\n") for l in f]
    head = [l for l in lines if l.startswith("#")]
    body = [l for l in lines if l and not l.startswith("#")]
    if how == "edit":
        fl = body[k-1].split("\t")
        fl[6] = fl[6] + "0"
        body[k-1] = "\t".join(fl)
    elif how == "hashedit":
        fl = body[k-1].split("\t")
        fl[-1] = ("0" if fl[-1][0] != "0" else "1") + fl[-1][1:]
        body[k-1] = "\t".join(fl)
    elif how == "del":
        del body[k-1]
    elif how == "swap":
        body[k-1], body[k] = body[k], body[k-1]
    elif how == "rechain":
        prev = "start"
        new = []
        for i, l in enumerate(body, 1):
            fl = l.split("\t")
            if i == k:
                fl[8] = "pass"
            fl[-2] = prev
            fl[-1] = hashlib.sha256("\t".join(fl[:-1]).encode("utf-8")).hexdigest()
            prev = fl[-1]
            new.append("\t".join(fl))
        body = new
    elif how == "prevonly":
        fl = body[k-1].split("\t")
        fl[-2] = "f" * 64
        fl[-1] = hashlib.sha256("\t".join(fl[:-1]).encode("utf-8")).hexdigest()
        body[k-1] = "\t".join(fl)
    elif how == "headedit":
        head[0] = head[0] + " (edited)"
    out = head[:]
    if how == "blank":
        for l in body:
            out.append(l)
            out.append("")
    else:
        out += body
    with open(fout, "w", encoding="utf-8") as f:
        f.write("\n".join(out) + "\n")
end

* ==============================================================================
* Test invpowlog-1: invariance on a small set built by hand, default options
* Verified: r(N), r(consistent), r(share) equal counts made by hand; the
* printed share and Wilson CI equal cii proportions (and the Wilson formula);
* the data in memory, and their sort order, are unchanged.
* ==============================================================================
display as text "{hline 70}"
display as text "TEST invpowlog-1: invariance basics"
clear
input id variant str10 answer
1 1 "a"
1 2 "a"
1 3 "a"
2 1 "b"
2 2 "b"
2 3 "c"
3 1 "c"
3 2 "c"
3 3 "c"
4 1 "a"
4 2 "b"
4 3 "c"
5 1 "d"
5 2 "d"
5 3 "d"
end
* shuffle the rows so the command has to sort
set seed 101
generate double u = runiform()
sort u
drop u
generate long order = _n
datasignature
local sig "`r(datasignature)'"
_cap "driftcheck invariance answer, id(id) variant(variant) minagree(0.5)"
assert $caprc == 0
* hand count: items 1, 3, 5 agree across wordings, items 2 and 4 do not
assert r(N) == 5
assert r(consistent) == 3
assert reldif(r(share), 3/5) < 1e-15
datasignature
assert "`r(datasignature)'" == "`sig'"
assert order == _n
_cistr 5 3 95
_hasline cap.log "`r(s)'"
assert r(found) == 1
_hasline cap.log "Items: 5, wordings per item: 3"
assert r(found) == 1
* by default (list 10) both inconsistent items are listed with their counts
_hasline cap.log "id 2: 2 different answers"
assert r(found) == 1
_hasline cap.log "id 4: 3 different answers"
assert r(found) == 1
_hasline cap.log "different answers"
assert r(count) == 2

* ==============================================================================
* Test invpowlog-2: the share and its CI against cii for many random sets
* Verified: for 20 simulated sets with 1 to 60 items, r(consistent) equals an
* independent count (min == max within item), and the printed CI equals cii
* proportions wilson at level 95 and at level(80).
* ==============================================================================
display as text "{hline 70}"
display as text "TEST invpowlog-2: share and CI against cii"
set seed 2026
forvalues rep = 1/20 {
    local nitem = ceil(60 * runiform())
    local nvar = 1 + ceil(4 * runiform())
    local pchg = runiform()
    clear
    quietly set obs `nitem'
    quietly generate int id = _n
    quietly expand `nvar'
    quietly bysort id: generate byte variant = _n
    quietly generate byte ans = 1
    quietly replace ans = 1 + floor(3*runiform()) if runiform() < `pchg'
    * independent count
    preserve
    quietly collapse (min) mn = ans (max) mx = ans, by(id)
    quietly count if mn == mx
    local k = r(N)
    restore
    local lev = cond(mod(`rep', 2), 95, 80)
    _cap "driftcheck invariance ans, id(id) variant(variant) minagree(0) level(`lev')"
    assert $caprc == 0
    assert r(N) == `nitem'
    assert r(consistent) == `k'
    assert reldif(r(share), `k'/`nitem') < 1e-15
    _cistr `nitem' `k' `lev'
    _hasline cap.log "`r(s)'"
    assert r(found) == 1
}

* ==============================================================================
* Test invpowlog-3: minagree boundary, the stop, and nostop
* Verified: share == minagree passes (3/4 and 9/10 at the boundary);
* share < minagree stops with r(9) and the stop message; nostop returns rc 0
* with r() set and prints "not stopping"; minagree(0) passes when no item
* agrees and minagree(1) passes when every item agrees.
* ==============================================================================
display as text "{hline 70}"
display as text "TEST invpowlog-3: minagree, stop, nostop"
clear
quietly set obs 10
generate id = _n
expand 2
bysort id: generate variant = _n
generate ans = 1
replace ans = 2 if id == 10 & variant == 2
* share = 9/10 exactly at the boundary
driftcheck invariance ans, id(id) variant(variant) minagree(0.9)
assert r(consistent) == 9
capture driftcheck invariance ans, id(id) variant(variant) minagree(0.9000001)
assert _rc == 9
_cap "driftcheck invariance ans, id(id) variant(variant) minagree(0.95)"
assert $caprc == 9
_hasline cap.log "driftcheck stops: the answers depend on the wording of the prompt"
assert r(found) == 1
_cap "driftcheck invariance ans, id(id) variant(variant) minagree(0.95) nostop"
assert $caprc == 0
assert r(N) == 10
assert r(consistent) == 9
_hasline cap.log "the answers depend on the wording; not stopping (nostop)"
assert r(found) == 1
* 3/4 at the boundary
keep if id <= 4
replace ans = 2 if id == 4 & variant == 2
driftcheck invariance ans, id(id) variant(variant) minagree(0.75)
assert r(share) == 0.75
capture driftcheck invariance ans, id(id) variant(variant) minagree(0.76)
assert _rc == 9
* none agree: share 0; minagree(0) passes, anything above stops
replace ans = variant
driftcheck invariance ans, id(id) variant(variant) minagree(0)
assert r(consistent) == 0
assert r(share) == 0
capture driftcheck invariance ans, id(id) variant(variant) minagree(0.01)
assert _rc == 9
* all agree (a single category): minagree(1) passes, the list is not printed
replace ans = 7
_cap "driftcheck invariance ans, id(id) variant(variant) minagree(1)"
assert $caprc == 0
assert r(share) == 1
_hasline cap.log "items whose answer depends"
assert r(found) == 0
_cistr 4 4 95
_hasline cap.log "`r(s)'"
assert r(found) == 1

* ==============================================================================
* Test invpowlog-4: list() limits the printed items; list(0) prints none
* Verified: with 6 inconsistent items, list(2) prints exactly 2 and the header
* says "first 2"; list(0) prints no header; list(100) prints all 6.
* ==============================================================================
display as text "{hline 70}"
display as text "TEST invpowlog-4: list()"
clear
quietly set obs 10
generate id = _n
expand 3
bysort id: generate variant = _n
generate ans = cond(id <= 6, variant, 1)
_cap "driftcheck invariance ans, id(id) variant(variant) minagree(0) list(2)"
assert r(consistent) == 4
_hasline cap.log "(first 2)"
assert r(found) == 1
_hasline cap.log "different answers"
assert r(count) == 2
_hasline cap.log "id 1: 3 different answers"
assert r(found) == 1
_cap "driftcheck invariance ans, id(id) variant(variant) minagree(0) list(0)"
_hasline cap.log "items whose answer depends"
assert r(found) == 0
_cap "driftcheck invariance ans, id(id) variant(variant) minagree(0) list(100)"
_hasline cap.log "different answers"
assert r(count) == 6
* default is 10
_cap "driftcheck invariance ans, id(id) variant(variant) minagree(0)"
_hasline cap.log "(first 10)"
assert r(found) == 1

* ==============================================================================
* Test invpowlog-5: id types: string, labeled numeric, multi-variable
* Verified: a string id, a numeric id with value labels (printed as labels),
* and a two-variable id give the same counts as a hand count; labeled answer
* codes are compared as codes; a string variant works.
* ==============================================================================
display as text "{hline 70}"
display as text "TEST invpowlog-5: id types"
clear
input str6 sid int nid str2 state byte item str8 wording byte code
"alpha" 1 "TX" 1 "plain" 1
"alpha" 1 "TX" 1 "reorder" 1
"beta"  2 "TX" 2 "plain" 1
"beta"  2 "TX" 2 "reorder" 2
"gamma" 3 "OK" 1 "plain" 3
"gamma" 3 "OK" 1 "reorder" 3
end
label define nidl 1 "Austin" 2 "Dallas" 3 "Tulsa"
label values nid nidl
label define codel 1 "transport" 2 "childcare" 3 "none"
label values code codel
_cap "driftcheck invariance code, id(sid) variant(wording) minagree(0.5)"
assert r(N) == 3 & r(consistent) == 2
_hasline cap.log "sid beta: 2 different answers"
assert r(found) == 1
_cap "driftcheck invariance code, id(nid) variant(wording) minagree(0.5)"
assert r(N) == 3 & r(consistent) == 2
_hasline cap.log "nid Dallas: 2 different answers"
assert r(found) == 1
_cap "driftcheck invariance code, id(state item) variant(wording) minagree(0.5)"
assert r(N) == 3 & r(consistent) == 2
_hasline cap.log "state item TX 2: 2 different answers"
assert r(found) == 1
* item alone does not identify rows with variant: item 1 appears in TX and OK
capture driftcheck invariance code, id(item) variant(wording) minagree(0.5)
assert _rc == 459
* a value label that maps two codes to the same text still counts two answers
label define codel 2 "transport", modify
driftcheck invariance code, id(sid) variant(wording) minagree(0.5)
assert r(consistent) == 2

* ==============================================================================
* Test invpowlog-6: unbalanced wordings, rows added and dropped, missing answers
* Verified: items with 1, 2, or 3 wordings are counted; the header prints the
* range "1-3"; an item with one wording counts as consistent; a missing
* answer counts as its own answer (two missings agree, missing vs a value
* disagrees), as for a string "" answer.
* ==============================================================================
display as text "{hline 70}"
display as text "TEST invpowlog-6: unbalanced, missing"
clear
input id variant ans
1 1 5
2 1 5
2 2 5
3 1 5
3 2 5
3 3 6
4 1 .
4 2 .
5 1 .
5 2 4
end
_cap "driftcheck invariance ans, id(id) variant(variant) minagree(0)"
assert r(N) == 5
assert r(consistent) == 3
_hasline cap.log "wordings per item: 1-3"
assert r(found) == 1
_hasline cap.log "id 3: 2 different answers"
assert r(found) == 1
_hasline cap.log "id 5: 2 different answers"
assert r(found) == 1
* the same as strings: "" plays the part of missing
tostring ans, replace
replace ans = "" if ans == "."
driftcheck invariance ans, id(id) variant(variant) minagree(0)
assert r(N) == 5 & r(consistent) == 3
* drop an item and add a new one
drop if id == 1
set obs `=_N + 2'
replace id = 9 in -2/l
replace variant = _n - (_N - 2) in -2/l
replace ans = "x" in -2/l
driftcheck invariance ans, id(id) variant(variant) minagree(0)
assert r(N) == 5 & r(consistent) == 3
* a single item
keep if id == 9
driftcheck invariance ans, id(id) variant(variant) minagree(1)
assert r(N) == 1 & r(consistent) == 1 & r(share) == 1

* ==============================================================================
* Test invpowlog-7: invariance error paths
* Verified: minagree() missing r(198); minagree outside [0,1] r(198); duplicate
* id-variant rows r(459); a missing variant value r(459); id() missing r(198);
* an unknown variable r(111); level(100) r(198); no varname r(100).
* ==============================================================================
display as text "{hline 70}"
display as text "TEST invpowlog-7: invariance errors"
clear
input id variant ans
1 1 1
1 2 1
2 1 2
2 2 2
end
capture driftcheck invariance ans, id(id) variant(variant)
assert _rc == 198
capture driftcheck invariance ans, id(id) variant(variant) minagree(1.01)
assert _rc == 198
capture driftcheck invariance ans, id(id) variant(variant) minagree(-0.01)
assert _rc == 198
capture driftcheck invariance ans, variant(variant) minagree(0.5)
assert _rc == 198
capture driftcheck invariance ans, id(id) minagree(0.5)
assert _rc == 198
capture driftcheck invariance ans, id(id) variant(nosuch) minagree(0.5)
assert _rc == 111
capture driftcheck invariance nosuch, id(id) variant(variant) minagree(0.5)
assert _rc == 111
capture driftcheck invariance ans, id(id) variant(variant) minagree(0.5) level(100)
assert _rc == 198
capture driftcheck invariance, id(id) variant(variant) minagree(0.5)
assert _rc == 100
preserve
expand 2 in 1
capture driftcheck invariance ans, id(id) variant(variant) minagree(0.5)
assert _rc == 459
restore
preserve
replace variant = . in 1
capture driftcheck invariance ans, id(id) variant(variant) minagree(0.5)
assert _rc == 459
restore
driftcheck invariance ans, id(id) variant(variant) minagree(0.5)
assert r(consistent) == 2

* ==============================================================================
* Test invpowlog-8: names that are prefixes of other names
* Verified: with variables ans/ans2, id/idx, v/variant, each name means
* exactly that variable (the counts follow the named variable); an
* abbreviation is refused with r(111) under varabbrev off.
* ==============================================================================
display as text "{hline 70}"
display as text "TEST invpowlog-8: prefix names"
clear
input id idx v variant ans ans2
1 1 1 1 1 1
1 2 2 2 1 2
2 1 1 1 3 3
2 2 2 2 4 3
end
* ans: item 1 agrees, item 2 not; ans2: item 1 not, item 2 agrees
driftcheck invariance ans, id(id) variant(v) minagree(0)
assert r(N) == 2 & r(consistent) == 1
driftcheck invariance ans2, id(id) variant(variant) minagree(0)
assert r(N) == 2 & r(consistent) == 1
* idx as the item and id as the wording: both idx items disagree on ans2
driftcheck invariance ans2, id(idx) variant(id) minagree(0)
assert r(N) == 2 & r(consistent) == 0
* these checks assume varabbrev off (abbreviations refused); keep the
* caller's setting and restore it afterward
local _va = c(varabbrev)
quietly set varabbrev off
capture driftcheck invariance an, id(id) variant(v) minagree(0)
assert _rc == 111
capture driftcheck invariance ans, id(id) variant(var) minagree(0)
assert _rc == 111
quietly set varabbrev `_va'

* ==============================================================================
* Test invpowlog-9: the zero-change bound 1 - alpha^(1/n) printed by power
* Verified: for n(1 7 25 400) at the default alpha and at alpha(0.10), each
* printed bound equals 100 times the upper end of cii proportions n 0, exact
* at level 100(1 - 2 alpha), which equals 1 - alpha^(1/n); the heading
* prints the one-sided level.
* ==============================================================================
display as text "{hline 70}"
display as text "TEST invpowlog-9: zero-change bound"
foreach a in 0.05 0.10 {
    if "`a'" == "0.05" _cap "driftcheck power, n(1 7 25 400) maxn(5)"
    else _cap "driftcheck power, n(1 7 25 400) alpha(`a') maxn(5)"
    assert $caprc == 0
    _hasline cap.log "(one-sided `=100*(1-`a')'% exact bound):"
    assert r(found) == 1
    foreach k in 1 7 25 400 {
        quietly cii proportions `k' 0, exact level(`=100 - 200*`a'')
        local ub = r(ub)
        assert reldif(`ub', 1 - `a'^(1/`k')) < 1e-8
        local want : display %8.0f `k' %13.1f 100*`ub' "%"
        _hasline cap.log "`want'"
        assert r(found) == 1
    }
}
* the default n() list is 10 20 30 50 100 200
_cap "driftcheck power, maxn(5)"
foreach k in 10 20 30 50 100 200 {
    local want : display %8.0f `k' %13.1f 100*(1 - 0.05^(1/`k')) "%"
    _hasline cap.log "`want'"
    assert r(found) == 1
}
_hasline cap.log "      40"
assert r(found) == 0

* ==============================================================================
* Test invpowlog-10: rows needed, checked by brute force
* Verified: for several p0/drop/alpha/power settings, r(n) and r(power) equal
* (a) a Stata brute force with binomial() (the lower tail, not binomialtail),
* (b) a Python brute force with exact binomial sums; at r(n) the exact test
* has size <= alpha and the power at r(n)-1 is below power() (or r(n) == 5).
* ==============================================================================
display as text "{hline 70}"
display as text "TEST invpowlog-10: rows needed"
capture program drop _need
program define _need, rclass
    args p0 drop alpha power maxn
    local p1 = `p0' - `drop'
    local found .
    local pwf .
    forvalues k = 5/`maxn' {
        local crit -1
        forvalues x = 0/`k' {
            if binomial(`k', `x', `p0') <= `alpha' local crit `x'
            else continue, break
        }
        if `crit' >= 0 {
            local pw = binomial(`k', `crit', `p1')
            * cross-check the lower tail with binomialtail
            assert reldif(`pw', 1 - binomialtail(`k', `crit' + 1, `p1')) < 1e-8
            if `pw' >= `power' {
                local found `k'
                local pwf `pw'
                continue, break
            }
        }
    }
    return scalar n = `found'
    return scalar power = `pwf'
end
local cases `" "0.95 0.10 0.05 0.80" "0.95 0.15 0.05 0.80" "0.90 0.20 0.10 0.90" "1 0.05 0.05 0.80" "0.80 0.30 0.01 0.95" "0.70 0.69 0.05 0.80" "'
foreach c of local cases {
    tokenize `c'
    local p0 `1'
    local drop `2'
    local alpha `3'
    local power `4'
    local maxn 1000
    driftcheck power, p0(`p0') drop(`drop') alpha(`alpha') power(`power') n(10)
    local dn = r(n)
    local dp = r(power)
    display as text "  p0 `p0' drop `drop' alpha `alpha' power `power': n = `dn', power = `dp'"
    _need `p0' `drop' `alpha' `power' `maxn'
    assert r(n) == `dn'
    assert reldif(r(power), `dp') < 1e-10
    python: _dc_power()
    assert `py_n' == `dn'
    assert reldif(`py_pw', `dp') < 1e-8
    assert `dp' >= `power'
    * at the answer the test has size <= alpha; one row fewer lacks power
    if `dn' > 5 {
        _need `p0' `drop' `alpha' `power' `=`dn' - 1'
        assert r(n) == .
    }
}
* the defaults are p0 0.95, drop 0.10, alpha 0.05, power 0.80
driftcheck power
local dn = r(n)
local dp = r(power)
driftcheck power, p0(0.95) drop(0.10) alpha(0.05) power(0.80) maxn(2000)
assert r(n) == `dn' & r(power) == `dp'
* p0 1 with drop 0.05: crit is n - 1, so power = 1 - 0.95^n; first n with >= .8
local k 5
while 1 - 0.95^`k' < 0.80 {
    local ++k
}
driftcheck power, p0(1) drop(0.05)
assert r(n) == `k'
assert reldif(r(power), 1 - 0.95^`k') < 1e-10

* ==============================================================================
* Test invpowlog-11: maxn() and no answer within it
* Verified: when no n <= maxn() reaches the power, r(n) is missing and the
* output says "more than # rows"; Python agrees there is no answer; maxn(4)
* searches nothing; a maxn() equal to the answer finds it.
* ==============================================================================
display as text "{hline 70}"
display as text "TEST invpowlog-11: maxn"
driftcheck power, p0(0.95) drop(0.10)
local full = r(n)
_cap "driftcheck power, p0(0.95) drop(0.10) maxn(`=`full' - 1')"
assert r(n) == .
_hasline cap.log "more than `=`full' - 1' rows"
assert r(found) == 1
local p0 0.95
local drop 0.10
local alpha 0.05
local power 0.80
local maxn = `full' - 1
python: _dc_power()
assert "`py_n'" == "."
driftcheck power, p0(0.95) drop(0.10) maxn(`full')
assert r(n) == `full'
driftcheck power, maxn(4)
assert r(n) == .
assert r(power) == .

* ==============================================================================
* Test invpowlog-12: power error paths
* Verified: p0 0 or above 1, drop 0 or negative, drop >= p0 give r(198);
* n() with 0, a negative, or a non-integer is refused by syntax (r(125/126)).
* ==============================================================================
display as text "{hline 70}"
display as text "TEST invpowlog-12: power errors"
capture driftcheck power, p0(0)
assert _rc == 198
capture driftcheck power, p0(1.01)
assert _rc == 198
capture driftcheck power, drop(0)
assert _rc == 198
capture driftcheck power, drop(-0.1)
assert _rc == 198
capture driftcheck power, p0(0.5) drop(0.5)
assert _rc == 198
capture driftcheck power, p0(0.5) drop(0.6)
assert _rc == 198
capture driftcheck power, n(0)
assert _rc == 125
capture driftcheck power, n(-3)
assert _rc == 125
capture driftcheck power, n(2.5)
assert _rc == 126
capture driftcheck power, maxn(2.5)
assert _rc == 198
* p0 exactly 1 is allowed
driftcheck power, p0(1) drop(0.5) n(5)
assert r(n) == 5

* ==============================================================================
* Test invpowlog-13: ledger lines from several subcommands
* Verified: labels, values, file (freeze and check), and invariance (pass,
* stop, nostop) each append one line; Python recomputes every SHA-256 and
* the chain from "start"; sequence numbers run 1..n; every line has 12
* fields; the check names, N fields, statistic, and status fields match what
* each command did; a stopping run still writes its "stop" line.
* ==============================================================================
display as text "{hline 70}"
display as text "TEST invpowlog-13: ledger lines"
capture erase ledger.log
import delimited using "$pkgroot/driftcheck_key.csv", clear varnames(1)
driftcheck freeze using key_ref, replace
import delimited using "$pkgroot/driftcheck_rerun.csv", clear varnames(1) stringcols(2)
driftcheck labels barrier using key_ref, id(id) minagree(0.5) log(ledger.log)
* values
clear
quietly set obs 30
generate id = _n
generate double x = _n / 3
driftcheck freeze using x_ref, replace
driftcheck values x using x_ref, id(id) log(ledger.log)
* file: freeze, then check
file open fh using data.csv, write text replace
file write fh "a,b" _n "1,2" _n
file close fh
driftcheck file data.csv, freeze(f_ref) replace log(ledger.log)
driftcheck file data.csv, check(f_ref) log(ledger.log)
* invariance: pass, stop (rc 9), nostop
clear
input id variant ans
1 1 1
1 2 1
2 1 1
2 2 2
3 1 4
3 2 4
end
driftcheck invariance ans, id(id) variant(variant) minagree(0.5) log(ledger.log)
capture driftcheck invariance ans, id(id) variant(variant) minagree(0.9) log(ledger.log)
assert _rc == 9
driftcheck invariance ans, id(id) variant(variant) minagree(0.9) nostop log(ledger.log)
local fn ledger.log
python: _dc_chain()
assert `py_ok' == 1
assert `py_n' == 7
assert `py_nhead' == 2
assert "`py_nfield'" == "12"
assert "`py_checks'" == "labels barrier|values x|file|file|invariance ans|invariance ans|invariance ans"
assert "`py_status'" == "pass pass pass pass pass stop stop"
_hasline ledger.log "share=0.6667"
assert r(count) == 3
* the N field of the invariance lines is the number of items
mata: L = select(cat("ledger.log"), substr(cat("ledger.log"), 1, 1) :!= "#")
mata: F = ustrsplit(L[5], char(9))
mata: st_local("n5", F[7]); st_local("st5", F[8]); st_local("c5", F[3])
assert "`n5'" == "3"
assert "`st5'" == "share=0.6667"
assert "`c5'" == "invariance ans"
driftcheck verifylog using ledger.log
assert r(N) == 7
assert r(broken) == 0
local lasthash "`py_last'"

* ==============================================================================
* Test invpowlog-14: verifylog after tampering
* Verified: editing one field of entry k, editing a stored hash, deleting a
* middle or the first entry, swapping two entries, and replacing a previous-
* hash (with the line rehashed) each stop with r(9) and report the first
* broken entry that the Python recomputation finds; r(N) counts the entries.
* ==============================================================================
display as text "{hline 70}"
display as text "TEST invpowlog-14: tampering"
local fin ledger.log
local i 0
foreach t in "edit 3 3 7" "edit 7 7 7" "edit 1 1 7" "hashedit 4 4 7" "del 4 4 6" ///
    "del 1 1 6" "swap 2 2 7" "swap 6 6 7" "prevonly 5 5 7" {
    tokenize `t'
    local how `1'
    local k `2'
    local wantbad `3'
    local wantn `4'
    local ++i
    local fout "tamper`i'.log"
    python: _dc_tamper()
    local fn "`fout'"
    python: _dc_chain()
    assert `py_ok' == 0
    assert `py_bad' == `wantbad'
    _cap "driftcheck verifylog using `fout'"
    assert $caprc == 9
    _hasline cap.log "the chain breaks at entry `wantbad' of `wantn'"
    assert r(found) == 1
    capture driftcheck verifylog using `fout'
    assert _rc == 9
    display as text "  `how' `k': stops at entry `wantbad' of `wantn'"
}

* ==============================================================================
* Test invpowlog-15: what verifylog accepts
* Verified: blank lines and an edited comment line do not break the chain;
* a ledger whose chain was recomputed after an edit passes (the chain shows
* consistency, not authorship); removing the last entry passes (a chain
* cannot detect truncation without an outside copy of the last hash), but
* the last hash then differs from the one recorded before.
* ==============================================================================
display as text "{hline 70}"
display as text "TEST invpowlog-15: accepted ledgers"
local fin ledger.log
foreach how in blank headedit {
    local fout "ok_`how'.log"
    local k 0
    python: _dc_tamper()
    driftcheck verifylog using `fout'
    assert r(N) == 7 & r(broken) == 0
}
local how rechain
local k 6
local fout "ok_rechain.log"
python: _dc_tamper()
driftcheck verifylog using ok_rechain.log
assert r(N) == 7 & r(broken) == 0
local fn ok_rechain.log
python: _dc_chain()
assert "`py_status'" == "pass pass pass pass pass pass stop"
assert "`py_last'" != "`lasthash'"
* truncation: drop the last entry
local how del
local k 7
local fout "ok_trunc.log"
python: _dc_tamper()
driftcheck verifylog using ok_trunc.log
assert r(N) == 6 & r(broken) == 0
local fn ok_trunc.log
python: _dc_chain()
assert "`py_last'" != "`lasthash'"
* appending to a truncated ledger chains onto its new last line
clear
input id variant ans
1 1 1
1 2 1
end
copy ok_trunc.log ok_trunc2.log, replace
driftcheck invariance ans, id(id) variant(variant) minagree(1) log(ok_trunc2.log)
driftcheck verifylog using ok_trunc2.log
assert r(N) == 7 & r(broken) == 0
* appending to a tampered ledger leaves it broken at the tampered entry
copy tamper1.log tamper1b.log, replace
driftcheck invariance ans, id(id) variant(variant) minagree(1) log(tamper1b.log)
capture driftcheck verifylog using tamper1b.log
assert _rc == 9
local fn tamper1b.log
python: _dc_chain()
assert `py_bad' == 3 & `py_n' == 8

* ==============================================================================
* Test invpowlog-16: verifylog errors and an empty ledger
* Verified: a missing ledger file gives r(601); no using gives r(100); a
* ledger with only its two header lines has 0 entries and is intact; a log
* path with a space in its name works for both writing and verifying.
* ==============================================================================
display as text "{hline 70}"
display as text "TEST invpowlog-16: verifylog errors"
capture erase no_such.log
capture driftcheck verifylog using no_such.log
assert _rc == 601
capture driftcheck verifylog
assert _rc == 100
file open fh using empty.log, write text replace
file write fh "# driftcheck log" _n "# seq" _n
file close fh
driftcheck verifylog using empty.log
assert r(N) == 0 & r(broken) == 0
capture erase "my ledger.log"
driftcheck invariance ans, id(id) variant(variant) minagree(1) log("my ledger.log")
driftcheck invariance ans, id(id) variant(variant) minagree(1) log("my ledger.log")
driftcheck verifylog using "my ledger.log"
assert r(N) == 2 & r(broken) == 0
local fn "my ledger.log"
python: _dc_chain()
assert `py_ok' == 1 & `py_n' == 2

* ==============================================================================
* Test invpowlog-17: invariance list order, id text, data and r() after a stop
* Verified: the listed items follow the sort order of id(), not the data
* order; an unlabeled value of a labeled numeric id prints as its number; a
* non-integer id prints in full; after a stop (rc 9) and after nostop the data
* and their sort order are unchanged and r(N), r(consistent), r(share) still
* hold the counts; an error before the check (r(198), r(459)) writes no
* ledger line and leaves the data unchanged.
* ==============================================================================
display as text "{hline 70}"
display as text "TEST invpowlog-17: list order, id text, state after a stop"
clear
input str3 sid variant ans
"c" 1 1
"c" 2 2
"a" 1 1
"a" 2 2
"b" 1 1
"b" 2 2
"d" 1 5
"d" 2 5
end
generate long order = _n
datasignature
local sig "`r(datasignature)'"
_cap "driftcheck invariance ans, id(sid) variant(variant) minagree(0.9) list(2)"
assert $caprc == 9
assert r(N) == 4 & r(consistent) == 1 & r(share) == 0.25
_hasline cap.log "sid a: 2 different answers"
assert r(found) == 1
_hasline cap.log "sid b: 2 different answers"
assert r(found) == 1
_hasline cap.log "sid c: 2 different answers"
assert r(found) == 0
datasignature
assert "`r(datasignature)'" == "`sig'"
assert order == _n
driftcheck invariance ans, id(sid) variant(variant) minagree(0.9) nostop
assert r(N) == 4 & r(consistent) == 1
datasignature
assert "`r(datasignature)'" == "`sig'"
assert order == _n
* errors before the check write no ledger line and leave the data alone
capture erase noline.log
capture driftcheck invariance ans, id(sid) variant(variant) minagree(2) log(noline.log)
assert _rc == 198
capture confirm file noline.log
assert _rc == 601
preserve
expand 2 in 1
capture driftcheck invariance ans, id(sid) variant(variant) minagree(0.5) log(noline.log)
assert _rc == 459
capture confirm file noline.log
assert _rc == 601
restore
datasignature
assert "`r(datasignature)'" == "`sig'"
* id text: an unlabeled value of a labeled id, and a non-integer id
clear
input double nid variant ans
1   1 1
1   2 2
2   1 1
2   2 2
1.5 1 3
1.5 2 4
end
label define nidl 1 "Austin"
label values nid nidl
_cap "driftcheck invariance ans, id(nid) variant(variant) minagree(0)"
assert r(N) == 3 & r(consistent) == 0
_hasline cap.log "nid Austin: 2 different answers"
assert r(found) == 1
_hasline cap.log "nid 2: 2 different answers"
assert r(found) == 1
_hasline cap.log "nid 1.5: 2 different answers"
assert r(found) == 1

* ==============================================================================
* Test invpowlog-18: the default level follows set level
* Verified: with set level 90 and no level(), the printed CI equals cii
* proportions wilson at level 90; level(95) then overrides it; after set
* level 95 the default and level(95) print the same CI.
* ==============================================================================
display as text "{hline 70}"
display as text "TEST invpowlog-18: set level"
clear
quietly set obs 40
generate id = _n
expand 3
bysort id: generate variant = _n
generate ans = cond(id <= 7 & variant == 3, 2, 1)
set level 90
_cap "driftcheck invariance ans, id(id) variant(variant) minagree(0)"
assert r(consistent) == 33
_cistr 40 33 90
_hasline cap.log "`r(s)'"
assert r(found) == 1
_cap "driftcheck invariance ans, id(id) variant(variant) minagree(0) level(95)"
_cistr 40 33 95
_hasline cap.log "`r(s)'"
assert r(found) == 1
set level 95
_cap "driftcheck invariance ans, id(id) variant(variant) minagree(0)"
_cistr 40 33 95
_hasline cap.log "`r(s)'"
assert r(found) == 1
* the 90 and 95 intervals differ, so the checks above are not vacuous
_cistr 40 33 90
local s90 "`r(s)'"
_cistr 40 33 95
assert "`r(s)'" != "`s90'"

* ==============================================================================
* Test invpowlog-19: the layout of a ledger written by log()
* Verified: a new ledger starts with the two documented header lines (exact
* text); each entry has 12 tab-separated fields: seq, a time stamp in
* YYYY-MM-DD HH:MM:SS form dated today, the check name, empty reference, LLM,
* fingerprint, and detail fields for invariance, N, statistic, status, the
* previous hash ("start" for the first entry), and a 64-hex SHA-256 that
* Python reproduces from the other 11 fields.
* ==============================================================================
display as text "{hline 70}"
display as text "TEST invpowlog-19: ledger layout"
clear
input id variant ans
1 1 1
1 2 1
2 1 3
2 2 4
end
capture erase lay.log
driftcheck invariance ans, id(id) variant(variant) minagree(0.5) log(lay.log)
capture driftcheck invariance ans, id(id) variant(variant) minagree(0.6) log(lay.log)
assert _rc == 9
mata: L = cat("lay.log")
mata: st_local("nl", strofreal(rows(L)))
assert `nl' == 4
mata: st_local("h1ok", strofreal(L[1] == "# driftcheck log, one line per check; the last field is the SHA-256 of the line, which includes the hash of the line before it"))
assert `h1ok' == 1
mata: st_local("h2ok", strofreal(L[2] == invtokens(("# seq", "time", "check", "reference", "llm", "fingerprint", "n", "statistic", "status", "detail", "previous", "hash"), char(9))))
assert `h2ok' == 1
local today = string(date(c(current_date), "DMY"), "%tdCCYY-NN-DD")
local prevhash "start"
forvalues j = 1/2 {
    mata: F = ustrsplit(L[2 + `j'], char(9))
    mata: st_local("nf", strofreal(cols(F)))
    assert `nf' == 12
    forvalues f = 1/12 {
        mata: st_local("f`f'", F[`f'])
    }
    assert "`f1'" == "`j'"
    assert ustrregexm("`f2'", "^[0-9]{4}-[0-9]{2}-[0-9]{2} [0-9]{2}:[0-9]{2}:[0-9]{2}$")
    assert substr("`f2'", 1, 10) == "`today'"
    assert "`f3'" == "invariance ans"
    assert "`f4'" == "" & "`f5'" == "" & "`f6'" == "" & "`f10'" == ""
    assert "`f7'" == "2"
    assert "`f8'" == "share=0.5000"
    assert "`f9'" == cond(`j' == 1, "pass", "stop")
    assert "`f11'" == "`prevhash'"
    assert ustrregexm("`f12'", "^[0-9a-f]{64}$")
    local prevhash "`f12'"
}
local fn lay.log
python: _dc_chain()
assert `py_ok' == 1 & `py_n' == 2 & "`py_last'" == "`prevhash'"

* ==============================================================================
* Test invpowlog-20: verifylog returns and messages
* Verified: on an intact ledger it prints "Log: 7 entries, chain intact" and
* returns r(N) 7, r(broken) 0; after a stop (rc 9) r(N) and r(broken) still
* hold the entry count and the first broken entry found by Python.
* ==============================================================================
display as text "{hline 70}"
display as text "TEST invpowlog-20: verifylog returns"
_cap "driftcheck verifylog using ledger.log"
assert $caprc == 0
_hasline cap.log "Log: 7 entries, chain intact"
assert r(found) == 1
foreach f in tamper1 tamper5 tamper7 {
    local fn "`f'.log"
    python: _dc_chain()
    capture driftcheck verifylog using `f'.log
    assert _rc == 9
    assert r(N) == `py_n'
    assert r(broken) == `py_bad'
    assert r(broken) > 0
}

* ==============================================================================
* Test invpowlog-21: what power prints, n() order, and r(power) without an answer
* Verified: the headings print p0, p0 - drop, alpha, and the found n with its
* power (%5.3f) and the one-sided level; n() rows print in the order given,
* duplicates included; when no n <= maxn() reaches the power, r(n) is
* missing and r(power) is the power at maxn() (brute force with binomial()).
* ==============================================================================
display as text "{hline 70}"
display as text "TEST invpowlog-21: power output"
_cap "driftcheck power, n(50 10 10) p0(0.90) drop(0.20) alpha(0.10) power(0.90)"
assert $caprc == 0
local dn = r(n)
local dp = r(power)
_hasline cap.log "(one-sided 90% exact bound):"
assert r(found) == 1
_hasline cap.log "from 0.90 to 0.70,"
assert r(found) == 1
_hasline cap.log "exact test at alpha 0.10:"
assert r(found) == 1
local want : display "  " `dn' " rows give power " %5.3f `dp'
_hasline cap.log "`want'"
assert r(found) == 1
local w10 : display %8.0f 10 %13.1f 100*(1 - 0.10^(1/10)) "%"
local w50 : display %8.0f 50 %13.1f 100*(1 - 0.10^(1/50)) "%"
_hasline cap.log "`w10'"
assert r(count) == 2
mata: C = cat("cap.log")
mata: i50 = select(1::rows(C), C :== "  " + st_local("w50"))
mata: i10 = select(1::rows(C), C :== "  " + st_local("w10"))
mata: st_local("order_ok", strofreal(rows(i50) == 1 & rows(i10) == 2 & i50[1] < i10[1]))
assert `order_ok' == 1
* no answer within maxn(50): r(power) is the power at n = 50
driftcheck power, maxn(50)
assert r(n) == .
local crit -1
forvalues x = 0/50 {
    if binomial(50, `x', 0.95) <= 0.05 local crit `x'
    else continue, break
}
assert reldif(r(power), binomial(50, `crit', 0.85)) < 1e-10
assert r(power) < 0.80

* ==============================================================================
* Test invpowlog-22: verifylog on a line that has no tab
* Verified: a foreign line with no tab appended to a ledger (or a non-ledger
* line the ledger was started on) is a broken entry: verifylog stops with
* r(9) at that entry, as it does for any other edit.
* BUG: verifylog fails with Mata error r(3301) on a line without a tab
* ==============================================================================
display as text "{hline 70}"
display as text "TEST invpowlog-22: verifylog on a line without a tab"
copy lay.log junk.log, replace
file open fh using junk.log, write text append
file write fh "hello" _n
file close fh
* BUG: verifylog fails with Mata error r(3301) on a line without a tab
capture driftcheck verifylog using junk.log
assert _rc == 9
assert r(broken) == 3 & r(N) == 3

* ==============================================================================
* Test invpowlog-23: power refuses alpha() and power() outside their range
* Verified: alpha() outside (0, 0.5) and power() outside (0, 1) give r(198),
* as labels does for alpha().
* BUG: power accepts alpha(0) (prints a "100%" bound and a rows-needed answer
* that comes from floating-point underflow) and power(0)
* ==============================================================================
display as text "{hline 70}"
display as text "TEST invpowlog-23: power alpha() and power() ranges"
* BUG: power does not validate alpha() or power()
foreach o in "alpha(0)" "alpha(-0.1)" "alpha(0.5)" "alpha(1.5)" "power(0)" "power(1.5)" {
    capture driftcheck power, `o' n(5) maxn(10)
    assert _rc == 198
}

display as result "BATTERY invpowlog PASSED"
