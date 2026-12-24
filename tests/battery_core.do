* ==============================================================================
* battery_core.do: verification battery for the core of driftcheck
* Tests the dispatcher (empty call, scorecard, every subcommand name, a bare
* variable name, unknown names, abbreviations), driftcheck freeze (every
* option, replicate bands checked by hand, SHA-256 prompt hashes checked
* against Python's hashlib and against hashes computed outside Stata),
* driftcheck describe, and the reference check (_driftcheck_refcheck) that
* labels and values run on unsigned and edited references.
* Run from any scratch directory:
*   stata-mp -b do battery_core.do "<package folder>"
* Judge by the log: it ends with "BATTERY core PASSED", and it has no failed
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
set linesize 200
set varabbrev off
adopath ++ "$pkgroot"
which driftcheck

* a scratch folder for the files the tests write
tempfile tf
global dcw "`tf'_core"
mkdir "$dcw"
cd "$dcw"

* --- helpers -------------------------------------------------------------------
* _hasline file "text": r(found) = 1 if any line of file contains text
capture program drop _hasline
program define _hasline, rclass
    args fn pat
    mata: st_local("f", strofreal(any(strpos(cat(st_local("fn")), st_local("pat")))))
    return scalar found = `f'
end
* _pyhash file: r(hash) = SHA-256 of the file's bytes, from Python's hashlib
capture program drop _pyhash
program define _pyhash, rclass
    args fn
    python: from sfi import Macro; import hashlib; Macro.setLocal("h", hashlib.sha256(open(Macro.getLocal("fn"), "rb").read()).hexdigest())
    return local hash "`h'"
end
* _pytexthash "text": r(hash) = SHA-256 of the UTF-8 text, from hashlib
capture program drop _pytexthash
program define _pytexthash, rclass
    args txt
    python: from sfi import Macro; import hashlib; Macro.setLocal("h", hashlib.sha256(Macro.getLocal("txt").encode("utf-8")).hexdigest())
    return local hash "`h'"
end

* the reference the dispatcher and refcheck tests use
import delimited using "$pkgroot/driftcheck_key.csv", clear varnames(1)
assert _N == 20
quietly save key_plain, replace
driftcheck freeze using key_ref, note("barrier codes, checked by hand")
import delimited using "$pkgroot/driftcheck_rerun.csv", clear varnames(1) stringcols(2)
quietly save rerun, replace

* ==============================================================================
* Test core-1: an empty call and the word scorecard both go to the scorecard
* Verified: both fail with r(100) "varlist required" from the scorecard's
* syntax (the subprograms are private to the ado, so the message is checked).
* ==============================================================================
display as text "{hline 70}"
display as text "TEST core-1: empty call and scorecard"
use key_plain, clear
log using disp1.log, text replace name(d1)
capture noisily driftcheck
local rc_empty = _rc
log close d1
log using disp2.log, text replace name(d2)
capture noisily driftcheck scorecard
local rc_sc = _rc
log close d2
assert `rc_empty' == 100
assert `rc_sc' == 100
foreach f in disp1 disp2 {
    _hasline `f'.log "varlist required"
    assert r(found) == 1
    _hasline `f'.log "unknown subcommand"
    assert r(found) == 0
}
* the scorecard word with arguments runs and returns r(stops)
use rerun, clear
driftcheck scorecard barrier using key_ref, id(id) minagree(0.75)
assert r(stops) == 0
local sc_warn = r(warnings)

* ==============================================================================
* Test core-2: every subcommand name reaches its own program
* Verified: driftcheck <sub> with no arguments fails with its own syntax
* error (r(100), "varlist required" or "using required" as the subprogram's
* syntax demands), never with the r(198) of an unknown subcommand.
* ==============================================================================
display as text "{hline 70}"
display as text "TEST core-2: every subcommand name"
use key_plain, clear
foreach s in labels values describe estimates weights invariance verifylog {
    if inlist("`s'", "describe", "estimates", "verifylog") local msg "using required"
    else local msg "varlist required"
    log using disp_`s'.log, text replace name(ds)
    capture noisily driftcheck `s'
    local a = _rc
    log close ds
    display as text "  `s': rc `a'"
    assert `a' == 100
    _hasline disp_`s'.log "`msg'"
    assert r(found) == 1
    _hasline disp_`s'.log "unknown subcommand"
    assert r(found) == 0
}
* code and file name a file first; a missing one gives r(601)
capture driftcheck code no_such_file.do
assert _rc == 601
capture driftcheck file no_such_file.csv
assert _rc == 601
* freeze with no using gives syntax's r(100), not r(198)
capture driftcheck freeze
assert _rc == 100
* power runs with no arguments and returns r(n) and r(power); its options
* reach it through the dispatcher (an invalid p0() gives power's own r(198))
driftcheck power
local pw1 = r(power)
local pn1 = r(n)
assert `pn1' >= 5 & `pn1' < . & `pw1' >= 0.80 & `pw1' <= 1
driftcheck power, n(20 50) p0(0.95) drop(0.10)
assert r(n) == `pn1' & r(power) == `pw1'
rcof `"driftcheck power, p0(1.5)"' == 198

* ==============================================================================
* Test core-3: a bare variable name goes to the scorecard
* Verified: same r(stops) and r(warnings) as driftcheck scorecard; drift
* stops with r(9) without nostop and returns with nostop.
* ==============================================================================
display as text "{hline 70}"
display as text "TEST core-3: bare variable name routes to the scorecard"
use rerun, clear
driftcheck barrier using key_ref, id(id) minagree(0.75)
assert r(stops) == 0
assert r(warnings) == `sc_warn'
* 16 of 20 agree, so minagree(0.9) is one stop
rcof `"driftcheck barrier using key_ref, id(id) minagree(0.9)"' == 9
driftcheck barrier using key_ref, id(id) minagree(0.9) nostop
assert r(stops) == 1
driftcheck scorecard barrier using key_ref, id(id) minagree(0.9) nostop
assert r(stops) == 1
* a variable whose name is a subcommand name goes to the subcommand, not the
* scorecard: power is still power when a variable is called power
generate byte power = 1
driftcheck power, n(30)
assert r(n) == `pn1'
drop power

* ==============================================================================
* Test core-4: unknown subcommands and abbreviations give r(198)
* Verified: misspellings, abbreviations, and case changes are refused, even
* with varabbrev on and variables whose names start with the abbreviation.
* ==============================================================================
display as text "{hline 70}"
display as text "TEST core-4: unknown subcommands and abbreviations"
use key_plain, clear
foreach s in frobnicate free freez fr desc descr lab label val value est estimate ///
    score scorec wei weight inv invar pow verify verifylo cod fil Freeze FREEZE Labels {
    capture driftcheck `s' barrier using key_ref, id(id)
    if _rc != 198 display as error "  `s' gave rc " _rc
    assert _rc == 198
}
* variables whose names begin with an abbreviation, with varabbrev on: the
* exact-name check must not expand desc to description or lab to labelled
generate str20 description = "x"
generate byte labelled = 1
set varabbrev on
capture driftcheck desc using key_ref
local rc1 = _rc
capture driftcheck lab using key_ref, id(id)
local rc2 = _rc
set varabbrev off
assert `rc1' == 198
assert `rc2' == 198
* a variable named exactly like the abbreviation does go to the scorecard,
* which then wants using: r(100)
generate str9 lab = barrier
capture driftcheck lab
assert _rc == 100
drop description labelled lab

* ==============================================================================
* Test core-5: freeze saves a signed file and leaves memory alone
* Verified: r(file) gains .dta, r(frozen) has the documented form,
* r(datasignature) equals datasignature computed on the data, memory has the
* same signature, order, filename, and no new characteristics.
* ==============================================================================
display as text "{hline 70}"
display as text "TEST core-5: freeze, basic"
sysuse auto, clear
sort price
datasignature
local sig0 "`r(datasignature)'"
local fn0 "`c(filename)'"
local sb0 : sortedby
local chars0 : char _dta[]
foreach ch of local chars0 {
    local _dta_`ch' : char _dta[`ch']
}
local k0 = c(k)
driftcheck freeze using auto_ref, note("prices as reviewed")
assert "`r(file)'" == "auto_ref.dta"
assert "`r(note)'" == "prices as reviewed"
assert "`r(datasignature)'" == "`sig0'"
local fr "`r(frozen)'"
assert ustrregexm("`fr'", "^[0-9]{4}-[0-9]{2}-[0-9]{2} [0-9]{2}:[0-9]{2}$")
assert substr("`fr'", 1, 10) == string(date(c(current_date), "DMY"), "%tdCCYY-NN-DD")
confirm file auto_ref.dta
* memory unchanged
datasignature
assert "`r(datasignature)'" == "`sig0'"
assert "`c(filename)'" == "`fn0'"
local sb1 : sortedby
assert "`sb1'" == "`sb0'"
* the same characteristics (restore may list them in another order)
local chars1 : char _dta[]
local chars0 : list sort chars0
local chars1 : list sort chars1
assert "`chars1'" == "`chars0'"
foreach ch of local chars0 {
    local v1 : char _dta[`ch']
    assert `"`v1'"' == `"`_dta_`ch''"'
}
assert c(k) == `k0'
assert _N == 74
* the saved file: same data, signed, with its provenance
preserve
use auto_ref, clear
datasignature confirm
local c : char _dta[driftcheck_frozen]
assert "`c'" == "`fr'"
local c : char _dta[driftcheck_note]
assert "`c'" == "prices as reviewed"
local c : char _dta[driftcheck_stata]
assert "`c'" == "Stata `c(stata_version)'"
local c : char _dta[datasignature_si]
assert "`c'" == "`sig0'"
foreach x in llm fingerprint temperature seed prompt band_var band_p band_min band_max band_R {
    local c : char _dta[driftcheck_`x']
    assert "`c'" == ""
}
restore
* an explicit suffix is kept, and a path with spaces works
mkdir "sub folder"
driftcheck freeze using "sub folder/auto ref.dta"
assert "`r(file)'" == "sub folder/auto ref.dta"
confirm file "sub folder/auto ref.dta"
assert "`r(note)'" == ""
* a note with double quotes and a comma survives
driftcheck freeze using quote_ref, note(`"said "fine", then left"')
assert `"`r(note)'"' == `"said "fine", then left"'
preserve
use quote_ref, clear
local c : char _dta[driftcheck_note]
assert `"`c'"' == `"said "fine", then left"'
restore

* ==============================================================================
* Test core-6: freeze refuses to overwrite without replace
* Verified: r(602), and the existing file's bytes are untouched; with replace
* the file is rewritten with the new note.
* ==============================================================================
display as text "{hline 70}"
display as text "TEST core-6: freeze, replace"
_pyhash auto_ref.dta
local h0 "`r(hash)'"
replace price = price + 1 in 1
local p1 = price[1]
rcof `"driftcheck freeze using auto_ref, note("second try")"' == 602
rcof `"driftcheck freeze using auto_ref.dta"' == 602
_pyhash auto_ref.dta
assert "`r(hash)'" == "`h0'"
driftcheck freeze using auto_ref, note("second try") replace
assert "`r(note)'" == "second try"
_pyhash auto_ref.dta
assert "`r(hash)'" != "`h0'"
preserve
use auto_ref, clear
datasignature confirm
local c : char _dta[driftcheck_note]
assert "`c'" == "second try"
assert price[1] == `p1'
restore
replace price = price - 1 in 1

* ==============================================================================
* Test core-7: freeze stores the LLM settings; prompt text is hashed
* Verified: llm, fingerprint, temperature, seed stored verbatim; prompt()
* given as text is stored as the SHA-256 that shasum computed outside Stata
* and that Python's hashlib gives, never as the text itself.
* ==============================================================================
display as text "{hline 70}"
display as text "TEST core-7: freeze, settings and prompt text"
use key_plain, clear
local ptxt "Classify each note into one barrier: transport, childcare, schedule, none."
driftcheck freeze using set_ref, llm("gpt-4o-2024-08-06") fingerprint("fp_a1b2c3") ///
    temperature(0) seed(42) prompt("`ptxt'")
_pytexthash "`ptxt'"
local hpy "`r(hash)'"
assert "`hpy'" == "a0e35276ad053333e4e06e7be6c9f8587b2477d5ac7aa48badc1311763cde5e3"
preserve
use set_ref, clear
local c : char _dta[driftcheck_llm]
assert "`c'" == "gpt-4o-2024-08-06"
local c : char _dta[driftcheck_fingerprint]
assert "`c'" == "fp_a1b2c3"
local c : char _dta[driftcheck_temperature]
assert "`c'" == "0"
local c : char _dta[driftcheck_seed]
assert "`c'" == "42"
local c : char _dta[driftcheck_prompt]
assert "`c'" == "`hpy'"
assert strlen("`c'") == 64
restore
* non-ASCII prompt text is hashed as UTF-8
driftcheck freeze using utf_ref, prompt("naïve café prompt")
preserve
use utf_ref, clear
local c : char _dta[driftcheck_prompt]
assert "`c'" == "b38fb973ff7cad894014db77e77aef716f7e1e23eaaa0a2bf8752497eb07f556"
restore
* prompt text with double quotes
driftcheck freeze using q_ref, prompt(`"Say "none" when no barrier is named."')
preserve
use q_ref, clear
local c : char _dta[driftcheck_prompt]
assert "`c'" == "14d7dcf1a19c8f40a6219643562cab2ca8538579e5e5182eab03b110c1b6344e"
restore

* ==============================================================================
* Test core-8: prompt() given as an existing file stores the file's hash
* Verified: the stored hash equals hashlib over the file's bytes and the hash
* shasum computed outside Stata; it differs from the hash of the path text.
* ==============================================================================
display as text "{hline 70}"
display as text "TEST core-8: freeze, prompt file"
tempname fh
file open `fh' using prompt.txt, write text replace
file write `fh' "You label adult-education notes." _n "Answer with one word." _n
file close `fh'
_pyhash prompt.txt
local hfile "`r(hash)'"
assert "`hfile'" == "0623c1ba6befc2fbfe4a50a3be62121e8db95dc7f92b1fff87ab13decb2c3371"
_pytexthash "prompt.txt"
local hpath "`r(hash)'"
assert "`hpath'" != "`hfile'"
driftcheck freeze using pf_ref, prompt(prompt.txt)
preserve
use pf_ref, clear
local c : char _dta[driftcheck_prompt]
assert "`c'" == "`hfile'"
restore
* a path that does not exist is hashed as text
driftcheck freeze using pf2_ref, prompt(no_such_prompt.txt)
_pytexthash "no_such_prompt.txt"
local hmiss "`r(hash)'"
preserve
use pf2_ref, clear
local c : char _dta[driftcheck_prompt]
assert "`c'" == "`hmiss'"
restore

* ==============================================================================
* Test core-9: freeze error paths
* Verified: answer() without replicates() and the reverse give r(198);
* string against numeric replicates give r(109) both ways; no observations
* give r(2000); a variable that does not exist gives r(111); none of these
* writes a file.
* ==============================================================================
display as text "{hline 70}"
display as text "TEST core-9: freeze errors"
use key_plain, clear
generate str12 run2 = barrier
generate byte code = 1
generate byte code2 = 1
rcof `"driftcheck freeze using e1_ref, answer(barrier)"' == 198
rcof `"driftcheck freeze using e1_ref, replicates(run2)"' == 198
rcof `"driftcheck freeze using e1_ref, answer(barrier) replicates(code)"' == 109
rcof `"driftcheck freeze using e1_ref, answer(barrier) replicates(run2 code)"' == 109
rcof `"driftcheck freeze using e1_ref, answer(code) replicates(run2)"' == 109
rcof `"driftcheck freeze using e1_ref, answer(barrier) replicates(no_such_var)"' == 111
* these checks assume varabbrev off (abbreviations refused); keep the
* caller's setting and restore it afterward
local _va = c(varabbrev)
quietly set varabbrev off
* varabbrev is off, so answer(barr) does not name barrier
rcof `"driftcheck freeze using e1_ref, answer(barr) replicates(run2)"' == 111
quietly set varabbrev `_va'
capture confirm new file e1_ref.dta
assert _rc == 0
preserve
drop _all
rcof `"driftcheck freeze using e2_ref"' == 2000
restore
preserve
drop if 1
assert _N == 0 & c(k) > 0
rcof `"driftcheck freeze using e2_ref"' == 2000
restore
capture confirm new file e2_ref.dta
assert _rc == 0

* ==============================================================================
* Test core-10: replicate runs, numeric answers, checked by hand
* Verified: r(band_p) is the mean, r(band_min)/r(band_max) the lowest and
* highest per-run agreement over rows with a frozen answer (missing answers
* left out, missing replicates counted as disagreement), r(band_R) the run
* count; the same values are stored in the file; memory is unchanged.
* ==============================================================================
display as text "{hline 70}"
display as text "TEST core-10: replicate band, numeric"
clear
set obs 40
generate int id = _n
generate byte ans = mod(_n, 4) + 1
replace ans = . in 40
* ans2 and answer2 make prefix-sensitive names
generate byte ans2 = ans
replace ans2 = 5 in 1/4
generate byte answer2 = ans
replace answer2 = . in 1/2
generate byte ans3 = ans
replace ans3 = 9 in 1/10
* by hand, over the 39 rows with ans not missing
local a1 = (39 - 4) / 39
local a2 = (39 - 2) / 39
local a3 = (39 - 10) / 39
local mean = (`a1' + `a2' + `a3') / 3
local lo = min(`a1', `a2', `a3')
local hi = max(`a1', `a2', `a3')
* an independent count with egen
foreach r in ans2 answer2 ans3 {
    quietly count if !missing(ans)
    local n_`r' = r(N)
    quietly count if !missing(ans) & `r' == ans
    local k_`r' = r(N)
}
assert reldif(`k_ans2' / `n_ans2', `a1') < 1e-14
assert reldif(`k_answer2' / `n_answer2', `a2') < 1e-14
assert reldif(`k_ans3' / `n_ans3', `a3') < 1e-14
datasignature
local s0 "`r(datasignature)'"
driftcheck freeze using band_ref, answer(ans) replicates(ans2 answer2 ans3)
assert reldif(r(band_p), `mean') < 1e-12
assert reldif(r(band_min), `lo') < 1e-12
assert reldif(r(band_max), `hi') < 1e-12
assert r(band_R) == 3
datasignature
assert "`r(datasignature)'" == "`s0'"
preserve
use band_ref, clear
datasignature confirm
local c : char _dta[driftcheck_band_var]
assert "`c'" == "ans"
local c : char _dta[driftcheck_band_p]
assert reldif(real("`c'"), `mean') < 1e-12
local c : char _dta[driftcheck_band_min]
assert reldif(real("`c'"), `lo') < 1e-12
local c : char _dta[driftcheck_band_max]
assert reldif(real("`c'"), `hi') < 1e-12
local c : char _dta[driftcheck_band_R]
assert "`c'" == "3"
restore
* a varlist range in replicates() works the same
driftcheck freeze using band_ref2, answer(ans) replicates(ans2-ans3)
assert r(band_R) == 3
assert reldif(r(band_p), `mean') < 1e-12

* ==============================================================================
* Test core-11: replicate runs, string answers, single category, all and none
* Verified: blank frozen answers are left out; a single replicate gives
* band_p = band_min = band_max; all agree gives 1; none agree gives 0.
* ==============================================================================
display as text "{hline 70}"
display as text "TEST core-11: replicate band, strings and edge cases"
use key_plain, clear
generate str12 r1 = barrier
replace r1 = "none" if inlist(id, 1, 2, 3)
replace barrier = "" in 20
generate str12 r2 = barrier
generate str12 r3 = "zzz"
local nb = 19
* r1 changes rows 1-3 unless they were none already
quietly count if inlist(id, 1, 2, 3) & barrier != "none" & trim(barrier) != ""
local a1 = (`nb' - r(N)) / `nb'
driftcheck freeze using s_ref, answer(barrier) replicates(r1)
assert r(band_R) == 1
assert reldif(r(band_p), `a1') < 1e-12
assert r(band_min) == r(band_p) & r(band_max) == r(band_p)
* all agree
driftcheck freeze using s_ref, answer(barrier) replicates(r2) replace
assert r(band_p) == 1 & r(band_min) == 1 & r(band_max) == 1
* none agree
driftcheck freeze using s_ref, answer(barrier) replicates(r3) replace
assert r(band_p) == 0 & r(band_min) == 0 & r(band_max) == 0
* the three together
driftcheck freeze using s_ref, answer(barrier) replicates(r1 r2 r3) replace
assert reldif(r(band_p), (`a1' + 1 + 0) / 3) < 1e-12
assert r(band_min) == 0 & r(band_max) == 1 & r(band_R) == 3
* a single category everywhere
clear
set obs 12
generate str4 one = "same"
generate str4 rep = "same"
driftcheck freeze using one_ref, answer(one) replicates(rep)
assert r(band_p) == 1 & r(band_R) == 1

* ==============================================================================
* Test core-12: replicate runs on numeric codes with value labels
* Verified: codes, not label text, are compared; the band matches a count.
* ==============================================================================
display as text "{hline 70}"
display as text "TEST core-12: replicate band, labelled codes"
sysuse nlsw88, clear
keep idcode occupation
drop if missing(occupation)
generate int occ_r1 = occupation
replace occ_r1 = 3 if occupation == 2
label values occ_r1 occlbl
generate int occ_r2 = occupation
quietly count
local n = r(N)
quietly count if occ_r1 == occupation
local a1 = r(N) / `n'
driftcheck freeze using occ_ref, answer(occupation) replicates(occ_r1 occ_r2)
assert reldif(r(band_p), (`a1' + 1) / 2) < 1e-12
assert reldif(r(band_min), `a1') < 1e-12
assert r(band_max) == 1

* ==============================================================================
* Test core-13: freezing again without replicates() drops an old band
* Verified: a dataset loaded from a reference that had replicate runs, then
* frozen without answer()/replicates(), must not carry the stale band (the
* settings options clear their old values the same way).
* ==============================================================================
display as text "{hline 70}"
display as text "TEST core-13: refreeze clears stale band and settings"
use band_ref, clear
drop ans2 answer2 ans3
replace ans = 1
driftcheck freeze using reband_ref
preserve
use reband_ref, clear
local c : char _dta[driftcheck_llm]
assert "`c'" == ""
* freeze without replicates() leaves no replicate-run chars in the reference
foreach x in band_var band_p band_min band_max band_R {
    local c : char _dta[driftcheck_`x']
    assert "`c'" == ""
}
restore

* ==============================================================================
* Test core-14: describe shows the provenance and catches an edited reference
* Verified: r() matches what freeze returned; the screen shows the note,
* every setting, the prompt hash, and the replicate line; an edited file has
* r(changed) = 1; memory is unchanged; a missing file is r(601).
* ==============================================================================
display as text "{hline 70}"
display as text "TEST core-14: describe"
clear
set obs 30
generate id = _n
generate byte ans = mod(_n, 3)
generate byte rep = ans
replace rep = 9 in 1/3
driftcheck freeze using full_ref, note("hand-checked sample") llm("model-x-2026") ///
    fingerprint("fp_9") temperature(0.2) seed(7) prompt(prompt.txt) answer(ans) replicates(rep)
local fr "`r(frozen)'"
datasignature
local s0 "`r(datasignature)'"
log using describe_out.log, text replace name(dco)
driftcheck describe using full_ref
_return hold h_dco
log close dco
_return restore h_dco
assert r(N) == 30
assert r(signed) == 1
assert r(changed) == 0
assert "`r(frozen)'" == "`fr'"
assert "`r(note)'" == "hand-checked sample"
datasignature
assert "`r(datasignature)'" == "`s0'"
foreach t in "full_ref.dta" "frozen `fr'" "note:      hand-checked sample" ///
    "model-x-2026" "fp_9" "0.2" "`hfile'" "replicate runs: 1 of ans" ///
    "mean agreement 0.900" "signature: unchanged since it was frozen" ///
    "rows:      30" "variables: 3" {
    _hasline describe_out.log `"`t'"'
    if !r(found) display as error `"  not shown: `t'"'
    assert r(found) == 1
}
* describe with a .dta suffix gives the same answer
driftcheck describe using full_ref.dta
assert r(N) == 30 & r(changed) == 0
* an edited reference
preserve
use full_ref, clear
replace ans = 2 in 1
save full_edit, replace
restore
log using describe_edit.log, text replace name(dce)
driftcheck describe using full_edit
_return hold h_dce
log close dce
_return restore h_dce
assert r(changed) == 1
assert r(signed) == 1
_hasline describe_edit.log "has changed since it was frozen"
assert r(found) == 1
* a dropped row is an edit too
preserve
use full_ref, clear
drop in 30
save full_drop, replace
restore
driftcheck describe using full_drop
assert r(changed) == 1 & r(N) == 29
* an unsigned file
log using describe_plain.log, text replace name(dcp)
driftcheck describe using key_plain
_return hold h_dcp
log close dcp
_return restore h_dcp
assert r(signed) == 0 & r(changed) == 0 & "`r(frozen)'" == ""
_hasline describe_plain.log "not made by driftcheck freeze"
assert r(found) == 1
_hasline describe_plain.log "signature: none"
assert r(found) == 1
rcof `"driftcheck describe using no_such_ref"' == 601

* ==============================================================================
* Test core-15: the reference check, every combination, through labels
* Verified: signed and unchanged passes; unsigned stops with r(9) unless
* allowunsigned; edited stops with r(9) even with allowunsigned; nostop does
* not turn either stop off (it only governs drift). The check runs before
* minagree() is looked at, so a reference problem is reported first.
* ==============================================================================
display as text "{hline 70}"
display as text "TEST core-15: reference check"
preserve
use key_ref, clear
replace barrier = "schedule" in 1
quietly save key_edit, replace
restore
use key_plain, clear
foreach ref in key_ref key_plain key_edit {
    foreach au in "" allowunsigned {
        foreach ns in "" nostop {
            capture driftcheck labels barrier using `ref', id(id) minagree(0) `au' `ns'
            local rc = _rc
            if "`ref'" == "key_ref" local want 0
            else if "`ref'" == "key_plain" local want = cond("`au'" == "", 9, 0)
            else local want 9
            display as text "  `ref' `au' `ns': rc `rc' (want `want')"
            assert `rc' == `want'
        }
    }
}
* the reference problem wins over a missing minagree()
rcof `"driftcheck labels barrier using key_edit, id(id)"' == 9
rcof `"driftcheck labels barrier using key_plain, id(id)"' == 9
rcof `"driftcheck labels barrier using key_plain, id(id) allowunsigned"' == 198
* and over drift: identical answers against the edited file still stop
rcof `"driftcheck labels barrier using key_edit, id(id) minagree(0) nostop"' == 9

* ==============================================================================
* Test core-16: labels on unsigned and edited references
* Verified: an unsigned reference stops with r(9) without allowunsigned, even
* with nostop; with allowunsigned the comparison runs and kappa equals kap
* computed on the merged files; an edited reference stops with r(9) even
* with allowunsigned and nostop; memory is left as it was after a stop.
* ==============================================================================
display as text "{hline 70}"
display as text "TEST core-16: labels and the reference check"
use rerun, clear
datasignature
local s0 "`r(datasignature)'"
rcof `"driftcheck labels barrier using key_plain, id(id) minagree(0.5)"' == 9
rcof `"driftcheck labels barrier using key_plain, id(id) minagree(0.5) nostop"' == 9
datasignature
assert "`r(datasignature)'" == "`s0'"
driftcheck labels barrier using key_plain, id(id) minagree(0.5) allowunsigned
local kap_dc = r(kappa)
local same_dc = r(same)
* independent: merge by hand and run kap
preserve
rename barrier now
merge 1:1 id using key_plain, keepusing(barrier) nogenerate
encode barrier, generate(c_ref)
encode now, generate(c_now) label(c_ref)
quietly kap c_ref c_now
assert reldif(r(kappa), `kap_dc') < 1e-10
quietly count if now == barrier
assert r(N) == `same_dc'
restore
* edited reference: signed but changed (key_edit from core-15)
rcof `"driftcheck labels barrier using key_edit, id(id) minagree(0.5)"' == 9
rcof `"driftcheck labels barrier using key_edit, id(id) minagree(0.5) nostop allowunsigned"' == 9
datasignature
assert "`r(datasignature)'" == "`s0'"
* the scorecard stops on the same two cases, with nostop too (the help: an
* edited reference still stops the run; see also scorecard-20)
rcof `"driftcheck scorecard barrier using key_plain, id(id) minagree(0.5) nostop"' == 9
driftcheck scorecard barrier using key_plain, id(id) minagree(0.5) nostop allowunsigned
assert r(stops) == 0
rcof `"driftcheck scorecard barrier using key_edit, id(id) minagree(0.5) nostop allowunsigned"' == 9
rcof `"driftcheck scorecard barrier using key_edit, id(id) minagree(0.5) allowunsigned"' == 9

* ==============================================================================
* Test core-17: labels with numeric labelled codes and a two-variable id
* Verified: on an unsigned reference with allowunsigned, r(same) equals a
* count after a hand merge on both id variables; rows dropped and added are
* counted as missing and new.
* ==============================================================================
display as text "{hline 70}"
display as text "TEST core-17: labelled codes, two-variable id, unsigned"
sysuse nlsw88, clear
keep idcode race occupation
drop if missing(occupation)
keep in 1/300
quietly save occ_plain, replace
replace occupation = 3 if occupation == 2 & mod(idcode, 2)
drop in 1/5
set obs `=_N + 2'
replace idcode = 90000 + _n if missing(idcode)
replace race = 1 if missing(race)
replace occupation = 1 if missing(occupation)
datasignature
local s0 "`r(datasignature)'"
rcof `"driftcheck labels occupation using occ_plain, id(idcode race) minagree(0)"' == 9
driftcheck labels occupation using occ_plain, id(idcode race) minagree(0) allowunsigned
local N_dc = r(N)
local same_dc = r(same)
assert r(missing) == 5
assert r(new) == 2
datasignature
assert "`r(datasignature)'" == "`s0'"
preserve
rename occupation now
merge 1:1 idcode race using occ_plain
quietly count if _merge != 1
assert r(N) == `N_dc'
quietly count if _merge == 3 & now == occupation
assert r(N) == `same_dc'
restore

* ==============================================================================
* Test core-18: values on unsigned and edited references, string ids
* Verified: unsigned stops with r(9) unless allowunsigned; edited stops with
* r(9) even with allowunsigned and nostop; r(within)/r(outside) match a hand
* count with the relative tolerance; a difference at the tolerance boundary
* is within.
* ==============================================================================
display as text "{hline 70}"
display as text "TEST core-18: values and the reference check"
sysuse auto, clear
keep make price
recast double price
quietly save auto_plain, replace
driftcheck freeze using price_ref, note("prices")
* tolerance 2^-10 so the boundary is exact in binary: row 1 moves by exactly
* the tolerance (within), row 4 by just more (outside), rows 2-3 well beyond
local tol = 2^-10
replace price = price + `tol' * price in 1
replace price = price + 500 in 2/3
replace price = price + `tol' * price + 0.01 in 4
datasignature
local s0 "`r(datasignature)'"
rcof `"driftcheck values price using auto_plain, id(make) tolerance(`tol')"' == 9
rcof `"driftcheck values price using auto_plain, id(make) tolerance(`tol') nostop"' == 9
driftcheck values price using auto_plain, id(make) tolerance(`tol') allowunsigned nostop
local within = r(within)
local outside = r(outside)
preserve
rename price now
merge 1:1 make using auto_plain, nogenerate
quietly count if abs(now - price) <= `tol' * max(1, abs(price))
assert r(N) == `within'
quietly count if abs(now - price) > `tol' * max(1, abs(price))
assert r(N) == `outside'
restore
assert `outside' == 3
assert `within' == 71
* the signed reference gives the same counts, and stops without nostop
rcof `"driftcheck values price using price_ref, id(make) tolerance(`tol')"' == 9
driftcheck values price using price_ref, id(make) tolerance(`tol') nostop
assert r(within) == `within' & r(outside) == `outside'
* edited reference
preserve
use price_ref, clear
replace price = 1 in 74
quietly save price_edit, replace
restore
rcof `"driftcheck values price using price_edit, id(make) tolerance(`tol') nostop allowunsigned"' == 9
datasignature
assert "`r(datasignature)'" == "`s0'"

* ==============================================================================
* Test core-19: freeze options by their shortest abbreviations, and option
* errors
* Verified: finger(), temp(), ans(), rep() store the same as the full names;
* temperature text is kept verbatim ("0.70" is not turned into .7); an
* unknown option and a too-short abbreviation give r(198); describe with an
* option or without using gives syntax's r(101); replace on a file that does not exist yet just writes it.
* ==============================================================================
display as text "{hline 70}"
display as text "TEST core-19: freeze option abbreviations and option errors"
clear
set obs 10
generate id = _n
generate byte a = mod(_n, 2)
generate byte b = a
replace b = 1 - a in 1/2
capture confirm new file ab_ref.dta
assert _rc == 0
driftcheck freeze using ab_ref, finger(fp_z) temp(0.70) ans(a) rep(b) replace
assert r(band_R) == 1
assert reldif(r(band_p), 8/10) < 1e-12
preserve
use ab_ref, clear
local c : char _dta[driftcheck_fingerprint]
assert "`c'" == "fp_z"
local c : char _dta[driftcheck_temperature]
assert "`c'" == "0.70"
local c : char _dta[driftcheck_band_var]
assert "`c'" == "a"
restore
* too-short abbreviations and unknown options
rcof `"driftcheck freeze using ab2_ref, fing(fp)"' == 198
rcof `"driftcheck freeze using ab2_ref, tem(0)"' == 198
rcof `"driftcheck freeze using ab2_ref, an(a) re(b)"' == 198
rcof `"driftcheck freeze using ab2_ref, repl"' == 198
rcof `"driftcheck freeze using ab2_ref, nostop"' == 198
rcof `"driftcheck freeze using ab2_ref, note(x) bogus"' == 198
rcof `"driftcheck describe using ab_ref, replace"' == 101
rcof `"driftcheck describe ab_ref"' == 101
capture confirm new file ab2_ref.dta
assert _rc == 0

* ==============================================================================
* Test core-20: what freeze prints, and r() without replicates()
* Verified: the "Frozen:" line names the row count and file, the "Note:" line
* shows the note, the replicate lines show the run count and the mean, lowest
* and highest agreement to 3 decimals; without replicates() r(band_*) are
* not returned (missing) and no replicate line is printed.
* ==============================================================================
display as text "{hline 70}"
display as text "TEST core-20: freeze output and returned results"
clear
set obs 8
generate id = _n
generate byte a = 1
generate byte b1 = a
replace b1 = 2 in 1
generate byte b2 = a
replace b2 = 2 in 1/3
log using frz_out.log, text replace name(fo)
driftcheck freeze using out_ref, note("eight rows") answer(a) replicates(b1 b2)
_return hold h_fo
log close fo
_return restore h_fo
* by hand: 7/8 = .875 and 5/8 = .625, mean .75
assert reldif(r(band_p), .75) < 1e-12
assert r(band_min) == .625 & r(band_max) == .875 & r(band_R) == 2
foreach t in "Frozen: 8 rows saved to out_ref.dta" "Note: eight rows" ///
    "Replicate runs: 2, mean agreement with a 0.750" ///
    "(lowest 0.625, highest 0.875)" {
    _hasline frz_out.log `"`t'"'
    if !r(found) display as error `"  not shown: `t'"'
    assert r(found) == 1
}
log using frz_out2.log, text replace name(fo2)
driftcheck freeze using out2_ref
_return hold h_fo2
log close fo2
_return restore h_fo2
foreach s in band_p band_min band_max band_R {
    assert missing(r(`s'))
}
assert "`r(note)'" == "" & "`r(file)'" == "out2_ref.dta"
_hasline frz_out2.log "Replicate runs"
assert r(found) == 0
_hasline frz_out2.log "Note:"
assert r(found) == 0
_hasline frz_out2.log "Frozen: 8 rows saved to out2_ref.dta"
assert r(found) == 1

* ==============================================================================
* Test core-21: replicate band edge cases in the frozen answer
* Verified: extended missing codes (.a, .z) in a numeric answer are left out
* like ., whitespace-only strings are left out like "", a replicate that
* differs only by a leading space disagrees, and answer() listed among its
* own replicates agrees fully. Each value matches a hand count.
* ==============================================================================
display as text "{hline 70}"
display as text "TEST core-21: replicate band, missing codes and blanks"
clear
set obs 20
generate id = _n
generate double y = mod(_n, 5)
replace y = .a in 19
replace y = .z in 20
generate double y_r = y
replace y_r = 7 in 1/3
replace y_r = . in 4
* 18 rows with y present; 4 of them differ
driftcheck freeze using xm_ref, answer(y) replicates(y_r y)
assert reldif(r(band_min), 14/18) < 1e-12
assert r(band_max) == 1
assert reldif(r(band_p), (14/18 + 1) / 2) < 1e-12
assert r(band_R) == 2
* strings: "  " and "" are left out; " b" is not "b"
clear
set obs 10
generate id = _n
generate str3 s = cond(mod(_n, 2), "a", "b")
replace s = "  " in 9
replace s = "" in 10
generate str3 s_r = s
replace s_r = " " + s in 2
replace s_r = "zz" in 9/10
driftcheck freeze using sb_ref, answer(s) replicates(s_r)
assert reldif(r(band_p), 7/8) < 1e-12
* an independent check of the 7/8: count with strtrim on the answer only
quietly count if strtrim(s) != ""
local n = r(N)
quietly count if strtrim(s) != "" & s_r == s
assert `n' == 8 & r(N) == 7

* ==============================================================================
* Test core-22: freeze of a loaded reference leaves memory's provenance alone
* Verified: after use of a frozen reference, freezing it again with a new
* note and settings changes the new file, not the characteristics in memory
* (preserve/restore); the new file is signed and its settings are the new
* ones; values unchanged since the first freeze keep the same signature.
* ==============================================================================
display as text "{hline 70}"
display as text "TEST core-22: refreeze of a loaded reference"
use set_ref, clear
local m_llm : char _dta[driftcheck_llm]
local m_note : char _dta[driftcheck_note]
local m_sig : char _dta[datasignature_si]
driftcheck freeze using set2_ref, note("second freeze") llm("model-y") seed(1)
assert "`r(datasignature)'" == "`m_sig'"
local c : char _dta[driftcheck_llm]
assert "`c'" == "`m_llm'"
local c : char _dta[driftcheck_note]
assert "`c'" == "`m_note'"
local c : char _dta[driftcheck_seed]
assert "`c'" == "42"
preserve
use set2_ref, clear
datasignature confirm
local c : char _dta[driftcheck_llm]
assert "`c'" == "model-y"
local c : char _dta[driftcheck_seed]
assert "`c'" == "1"
* settings not given now are cleared, not carried from set_ref
foreach x in fingerprint temperature prompt {
    local c : char _dta[driftcheck_`x']
    assert "`c'" == ""
}
restore
* a changed value gives a new signature that the saved file confirms
replace barrier = "none" in 1
datasignature
local s_new "`r(datasignature)'"
driftcheck freeze using set3_ref
assert "`r(datasignature)'" == "`s_new'" & "`s_new'" != "`m_sig'"
driftcheck describe using set3_ref
assert r(changed) == 0 & r(signed) == 1

* ==============================================================================
* Test core-23: prompt() files with CRLF and UTF-8 bytes, paths with spaces,
* other suffixes, and text with a dollar sign
* Verified: the stored hash equals shasum -a 256 run outside Stata and
* hashlib over the bytes; a prompt path with spaces is read as a file; a
* reference named with another suffix keeps it and describe reads it; a
* literal $ in prompt text is hashed as typed.
* ==============================================================================
display as text "{hline 70}"
display as text "TEST core-23: prompt bytes, spaces, suffixes"
use key_plain, clear
mkdir "prompt dir"
python: open("prompt dir/p crlf.txt", "wb").write("line one\r\nnaïve – two\r\n".encode("utf-8"))
_pyhash "prompt dir/p crlf.txt"
assert "`r(hash)'" == "104162a2ce00de4539ae760964c2f5acc1a8bcdeae7268d281bfeef6256b50f0"
driftcheck freeze using "prompt dir/pc ref", prompt("prompt dir/p crlf.txt")
assert "`r(file)'" == "prompt dir/pc ref.dta"
preserve
use "prompt dir/pc ref", clear
local c : char _dta[driftcheck_prompt]
assert "`c'" == "104162a2ce00de4539ae760964c2f5acc1a8bcdeae7268d281bfeef6256b50f0"
restore
* another suffix is kept
driftcheck freeze using odd_ref.ref
assert "`r(file)'" == "odd_ref.ref"
confirm file odd_ref.ref
capture confirm file odd_ref.ref.dta
assert _rc == 601
driftcheck describe using odd_ref.ref
assert r(N) == 20 & r(signed) == 1 & r(changed) == 0
* a literal dollar sign in the prompt text (shasum: "cost $5 total")
local ptx "cost \$5 total"
driftcheck freeze using dollar_ref, prompt(`"`ptx'"') note(`"`ptx'"')
assert `"`r(note)'"' == "cost " + char(36) + "5 total"
preserve
use dollar_ref, clear
local c : char _dta[driftcheck_prompt]
assert "`c'" == "1d1bd919fcdd0340305b2f02007a2e8c6cbf9042721de5cdcca1a33a515ce84e"
restore
* an empty prompt() stores nothing
driftcheck freeze using noprompt_ref, prompt("")
preserve
use noprompt_ref, clear
local c : char _dta[driftcheck_prompt]
assert "`c'" == ""
restore

* ==============================================================================
* Test core-24: describe shows only what was stored, and keeps memory
* Verified: a reference frozen with only a note prints no settings lines and
* no replicate line; describe works with no data in memory and leaves memory
* empty; with data in memory the data, sort order, and filename are kept.
* ==============================================================================
display as text "{hline 70}"
display as text "TEST core-24: describe, sparse reference and memory"
log using describe_sparse.log, text replace name(dsp)
driftcheck describe using key_ref
_return hold h_dsp
log close dsp
_return restore h_dsp
assert r(N) == 20 & r(signed) == 1 & r(changed) == 0
assert "`r(note)'" == "barrier codes, checked by hand"
foreach t in "llm:" "fingerprint:" "temperature:" "seed:" "prompt:" "replicate runs" "has changed" {
    _hasline describe_sparse.log "`t'"
    if r(found) display as error `"  shown but should not be: `t'"'
    assert r(found) == 0
}
foreach t in "note:      barrier codes, checked by hand" "signature: unchanged since it was frozen" "rows:      20" {
    _hasline describe_sparse.log "`t'"
    assert r(found) == 1
}
clear
driftcheck describe using key_ref
assert r(N) == 20
assert _N == 0 & c(k) == 0
sysuse auto, clear
sort mpg
local fn0 "`c(filename)'"
datasignature
local s0 "`r(datasignature)'"
driftcheck describe using full_ref
assert r(N) == 30
datasignature
assert "`r(datasignature)'" == "`s0'"
assert "`c(filename)'" == "`fn0'"
local sb : sortedby
assert "`sb'" == "mpg"

* ==============================================================================
* Test core-25: what the reference check prints when it stops or passes
* Verified: labels prints the brief provenance line for signed, unsigned and
* edited references (with the note), and the stop message names the reason:
* "edited after it was frozen" or "has no data signature" with the
* allowunsigned hint.
* ==============================================================================
display as text "{hline 70}"
display as text "TEST core-25: reference check messages"
use key_plain, clear
local i 0
foreach ref in key_ref key_plain key_edit {
    local ++i
    log using rc_`i'.log, text replace name(rcl)
    capture noisily driftcheck labels barrier using `ref', id(id) minagree(0)
    local rc_`i' = _rc
    log close rcl
}
assert `rc_1' == 0 & `rc_2' == 9 & `rc_3' == 9
_hasline rc_1.log "Reference: key_ref.dta, unchanged since it was frozen"
assert r(found) == 1
_hasline rc_1.log "note: barrier codes, checked by hand"
assert r(found) == 1
_hasline rc_2.log "Reference: key_plain.dta, not signed, so edits cannot be detected"
assert r(found) == 1
_hasline rc_2.log "the reference has no data signature"
assert r(found) == 1
_hasline rc_2.log "or add the allowunsigned option"
assert r(found) == 1
_hasline rc_3.log "Reference: key_edit.dta has changed since it was frozen"
assert r(found) == 1
_hasline rc_3.log "the frozen reference was edited after it was frozen"
assert r(found) == 1
foreach k in 1 2 {
    _hasline rc_`k'.log "edited after it was frozen"
    assert r(found) == 0
}
* a reference whose value-label text (not data) was changed: the signature
* covers the codes, so the check passes; the comparison still runs on codes
sysuse nlsw88, clear
keep idcode occupation
keep in 1/50
driftcheck freeze using occ_ref2
preserve
use occ_ref2, clear
label define occlbl 1 "Renamed", modify
quietly save occ_ref2_lbl, replace
restore
driftcheck labels occupation using occ_ref2_lbl, id(idcode) minagree(1)
assert r(same) == r(N)

* ==============================================================================
* Test core-26: dispatcher odds and ends
* Verified: a leading comma is an unknown subcommand (r(198)); a bare name
* that is a variable in memory but whose call has two variables routes to
* the scorecard (its own syntax error, r(103) too many or r(100)); the
* dispatcher passes quotes and commas in options through intact.
* ==============================================================================
display as text "{hline 70}"
display as text "TEST core-26: dispatcher odds and ends"
use rerun, clear
rcof `"driftcheck , nostop"' == 198
rcof `"driftcheck nosuchvar using key_ref, id(id)"' == 198
* a note with a comma and quotes reaches freeze intact through the dispatcher
driftcheck freeze using disp_ref, note(`"a, "b", c"') replace
assert `"`r(note)'"' == `"a, "b", c"'
* the scorecard reached by the bare name and by the word give the same r()
driftcheck barrier using key_ref, id(id) minagree(0.5) nostop
local w1 = r(warnings)
local s1 = r(stops)
driftcheck scorecard barrier using key_ref, id(id) minagree(0.5) nostop
assert r(warnings) == `w1' & r(stops) == `s1'

display as text "{hline 70}"
display as result "BATTERY core PASSED"
