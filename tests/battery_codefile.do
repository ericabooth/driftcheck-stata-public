* ==============================================================================
* battery_codefile.do: test battery for driftcheck code and driftcheck file
* What it tests:
*   driftcheck code: set seed, set rng, version, reps(), random-number
*     functions and commands, Python random calls, sort without stable,
*     comments (* // and trailing //), freeze/compare/replace/nostop/
*     allowunsigned/log, missing (r(601)) and empty (r(2000)) do-files.
*   driftcheck file: SHA-256 and byte count checked against Python hashlib,
*     error pages refused, minsize(), check()/allowchange/nostop/
*     allowunsigned/replace/log.
* Run from any scratch directory:
*   stata-mp -b do battery_codefile.do "<package folder>"
* Judge by the log: it ends with "BATTERY codefile PASSED", and it has no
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
global dcw "`tf'_codefile"
mkdir "$dcw"
cd "$dcw"

* --- helpers ------------------------------------------------------------------
* mkdo: write a text file, one argument per line (compound quotes allowed)
capture program drop mkdo
program define mkdo
    gettoken fn 0 : 0
    tempname fh
    file open `fh' using `"`fn'"', write text replace
    foreach l of local 0 {
        file write `fh' `"`macval(l)'"' _n
    }
    file close `fh'
end

* independent Python helpers: SHA-256 and size of a file, the hash chain of a
* driftcheck log, a text search, and a writer for text with backticks and $
python:
import hashlib, os
from sfi import Macro
def dc_hash(p):
    with open(p, "rb") as f:
        Macro.setGlobal("PYH", hashlib.sha256(f.read()).hexdigest())
    Macro.setGlobal("PYSIZE", str(os.path.getsize(p)))
def dc_chain(p):
    with open(p, encoding="utf-8") as f:
        rows = [l.rstrip("\n") for l in f if l.strip() and not l.startswith("#")]
    prev = "start"
    ok = 1
    for i, l in enumerate(rows):
        body, h = l.rsplit("\t", 1)
        fl = body.split("\t")
        if hashlib.sha256(body.encode("utf-8")).hexdigest() != h:
            ok = 0
        if fl[-1] != prev:
            ok = 0
        if fl[0] != str(i + 1):
            ok = 0
        if len(fl) != 11:
            ok = 0
        prev = h
    Macro.setGlobal("CHAIN_OK", str(ok))
    Macro.setGlobal("NLINES", str(len(rows)))
    last = rows[-1].split("\t")
    for j, v in enumerate(last):
        Macro.setGlobal("F" + str(j + 1), v)
def dc_find(p, s):
    with open(p, encoding="utf-8") as f:
        txt = f.read()
    Macro.setGlobal("FOUND", str(txt.count(s)))
def dc_write(p, s):
    s = s.replace("<BT>", chr(96)).replace("<DOL>", chr(36)).replace("<NL>", chr(10)).replace("<TAB>", chr(9))
    with open(p, "w") as f:
        f.write(s)
end

* ==============================================================================
* CODE
* ==============================================================================

* Test codefile-1: a do-file with every setting kind
* verifies r(seeds) r(rng) r(versions) r(reps) r(draws) r(warnings) and r(hash) against Python hashlib
mkdo full.do "version 16.1" "set rng mt64s" "set seed 2026" "sysuse auto, clear" ///
    "generate u = runiform()" "generate z = rnormal(0, 1)" ///
    "bootstrap r(mean), reps(250): summarize price" "sort foreign" ///
    "sort rep78, stable" "generate rtest = sqrt(price) + abs(mpg)"
driftcheck code full.do
assert "`r(seeds)'" == "2026"
assert "`r(rng)'" == "mt64s"
assert "`r(versions)'" == "16.1"
assert "`r(reps)'" == "250"
assert r(draws) == 3
assert r(warnings) == 0
local h "`r(hash)'"
python: dc_hash("full.do")
assert "`h'" == "$PYH"
assert strlen("`h'") == 64

* Test codefile-2: comments are ignored (* // indented and trailing //)
* verifies settings and draws inside comments are not counted, and code before a trailing // is
mkdo comm.do "* set seed 1" "// generate u = runiform()" ///
    "   * bootstrap r(mean), reps(99): summarize price" "   // set rng kiss32" ///
    "generate x = 2*3 // rnormal() reps(7)" ///
    "display 5 * 4" "version 15 // set seed 9"
driftcheck code comm.do
assert "`r(seeds)'" == ""
assert "`r(rng)'" == ""
assert "`r(versions)'" == "15"
assert "`r(reps)'" == ""
assert r(draws) == 0
assert r(warnings) == 0

* Test codefile-3: every random-number function and command is a draw; look-alikes are not
* verifies r(draws) equals the 28 draw lines written (14 functions, 11 commands, 3 vce/bayes forms)
mkdo draws.do "set seed 1" ///
    "generate a1 = runiform()" "generate a2 = runiformint(1, 6)" "generate a3 = rnormal()" ///
    "generate a4 = rbinomial(10, .5)" "generate a5 = rpoisson(3)" "generate a6 = rbeta(1, 2)" ///
    "generate a7 = rgamma(1, 1)" "generate a8 = rchi2(2)" "generate a9 = rexponential(1)" ///
    "generate b1 = rlogistic()" "generate b2 = rt(5)" "generate b3 = rhypergeometric(10, 5, 3)" ///
    "generate b4 = rnbinomial(2, .5)" "generate b5 = rweibull(1, 1)" ///
    "bootstrap, reps(20): regress price mpg" "bsample 50" ///
    "simulate m = r(mean), reps(10): mysim" "permute foreign diff = r(d), reps(10): mytest" ///
    "jackknife: regress price mpg" "sample 50" "splitsample, generate(half)" ///
    "drawnorm x1 x2, n(100)" "corr2data y1 y2, n(100)" ///
    "bayesmh price mpg, likelihood(normal({var})) prior({price:}, flat)" ///
    "mi impute regress rep78 = mpg, add(5)" ///
    "regress price mpg, vce(bootstrap)" "regress price mpg, vce(jackknife)" ///
    "bayes: regress price mpg" ///
    "generate n1 = sqrt(4)" "generate n2 = rtrim(make)" "generate n3 = strtrim(make)" ///
    "generate n4 = invt(5, .5)" "local mysample 1" "generate sampled = 1" ///
    "generate simulated = 1" "generate n5 = abs(-1)" "generate permuted = 2"
driftcheck code draws.do
assert r(draws) == 28
assert "`r(seeds)'" == "1"
assert r(warnings) == 0

* Test codefile-4: draws with no seed stop; nostop continues; no draws and no seed passes
* verifies r(9) by default, rc 0 under nostop with r(draws) 1 r(seeds) "" r(warnings) 1
mkdo noseed.do "sysuse auto, clear" "generate u = runiform()"
capture driftcheck code noseed.do
assert _rc == 9
capture noisily driftcheck code noseed.do, nostop
assert _rc == 0
assert r(draws) == 1
assert "`r(seeds)'" == ""
assert r(warnings) == 1
mkdo norand.do "sysuse auto, clear" "summarize price"
driftcheck code norand.do
assert r(draws) == 0
assert r(warnings) == 0

* Test codefile-5: a draw before the first seed, and versions before 14 without set rng
* verifies the warning count for each case and that a warning alone does not stop
mkdo late.do "generate u = runiform()" "set seed 1"
driftcheck code late.do
assert r(warnings) == 1
assert r(draws) == 1
mkdo v13.do "version 13" "set seed 1" "generate u = runiform()"
driftcheck code v13.do
assert r(warnings) == 1
mkdo v13rng.do "version 13" "set rng kiss32" "set seed 1" "generate u = runiform()"
driftcheck code v13rng.do
assert r(warnings) == 0
assert "`r(rng)'" == "kiss32"
mkdo v14.do "version 14" "set seed 1" "generate u = runiform()"
driftcheck code v14.do
assert r(warnings) == 0
mkdo v12.do "version 12.1" "version 13" "set seed 1" "generate u = runiform()"
driftcheck code v12.do
assert r(warnings) == 2
assert "`r(versions)'" == "12.1 13"
mkdo v13nodraw.do "version 13" "summarize price"
driftcheck code v13nodraw.do
assert r(warnings) == 0
* draw first, then seed, under version 13: both warnings
mkdo both.do "version 13" "generate u = runiform()" "set seed 1"
driftcheck code both.do
assert r(warnings) == 2

* Test codefile-6: several seeds, reps() and prefixed set seed accumulate in file order
* verifies r(seeds) "1 5 6 7 99", r(reps) "100 200", and version-prefix form "version 13: set seed"
mkdo multi.do "set seed 1" "capture set seed 5" "quietly set seed 6" "version 13: set seed 7" ///
    "bootstrap r(mean), reps(100): summarize price" "generate u = runiform()" ///
    "set seed 99" "permute foreign d = r(d), reps(200): mytest"
driftcheck code multi.do
assert "`r(seeds)'" == "1 5 6 7 99"
assert "`r(reps)'" == "100 200"
assert "`r(versions)'" == "13"
assert r(draws) == 3

* Test codefile-7: Python random calls and sort without stable are noted, not counted as draws
* verifies r(draws) 0, no stop, and the printed counts (5 Python lines, 2 unstable sorts)
mkdo py.do "sort id" "quietly sort id" "sort id, stable" "gsort -id" "python:" ///
    "import numpy as np" "import random" "np.random.seed(5)" ///
    "rng = np.random.default_rng(5)" "random.seed(5)" "x = random.random()" ///
    "torch.manual_seed(5)" "end"
capture log close pyn
log using pyn.txt, text name(pyn) replace
driftcheck code py.do
local d = r(draws)
log close pyn
assert `d' == 0
python: dc_find("pyn.txt", "found on 5 lines")
assert $FOUND == 1
python: dc_find("pyn.txt", "sort without stable:  2 lines")
assert $FOUND == 1
* a Python seed does not cover a Stata draw
mkdo pymix.do "python:" "random.seed(5)" "end" "generate u = runiform()"
capture driftcheck code pymix.do
assert _rc == 9

* Test codefile-8: freeze writes a signed one-row reference with the parsed settings
* verifies the reference's variables, values, note, and data signature; .dta added to the name
driftcheck code full.do, freeze(code_ref)
confirm file code_ref.dta
local fullhash "`r(hash)'"
preserve
use code_ref, clear
assert _N == 1
assert seeds == "2026" & rng == "mt64s" & versions == "16.1" & reps == "250"
assert draws == 3
assert hash == "`fullhash'"
local n : char _dta[driftcheck_note]
assert "`n'" == "code check of full.do"
local fz : char _dta[driftcheck_frozen]
assert "`fz'" != ""
datasignature confirm
restore
* an existing reference is replaced only with replace
capture driftcheck code full.do, freeze(code_ref)
assert _rc == 602
driftcheck code full.do, freeze(code_ref.dta) replace
confirm file code_ref.dta

* Test codefile-9: compare: unchanged passes; changed or removed seed/rng stops; reps/version warn
* verifies rc and r(warnings) for each kind of edit, and nostop
copy full.do work.do, replace
driftcheck code work.do, freeze(work_ref) replace
driftcheck code work.do, compare(work_ref)
assert r(warnings) == 0
* only a comment added: text changed, settings not
mkdo work.do "* rewritten by the assistant" "version 16.1" "set rng mt64s" "set seed 2026" ///
    "sysuse auto, clear" "generate u = runiform()" "generate z = rnormal(0, 1)" ///
    "bootstrap r(mean), reps(250): summarize price"
driftcheck code work.do, compare(work_ref)
assert r(warnings) == 0
assert "`r(hash)'" != "`fullhash'"
* changed seed stops
mkdo work.do "version 16.1" "set rng mt64s" "set seed 42" "generate u = runiform()" ///
    "bootstrap r(mean), reps(250): summarize price"
capture driftcheck code work.do, compare(work_ref)
assert _rc == 9
capture noisily driftcheck code work.do, compare(work_ref) nostop
assert _rc == 0
assert "`r(seeds)'" == "42"
* removed seed, draws remain: stops
mkdo work.do "version 16.1" "set rng mt64s" "generate u = runiform()" ///
    "bootstrap r(mean), reps(250): summarize price"
capture driftcheck code work.do, compare(work_ref)
assert _rc == 9
* removed seed and all draws: still stops, the seed changed
mkdo work.do "version 16.1" "set rng mt64s" "summarize price"
capture driftcheck code work.do, compare(work_ref)
assert _rc == 9
* changed rng stops; removed rng stops
mkdo work.do "version 16.1" "set rng kiss32" "set seed 2026" "generate u = runiform()" ///
    "bootstrap r(mean), reps(250): summarize price"
capture driftcheck code work.do, compare(work_ref)
assert _rc == 9
mkdo work.do "version 16.1" "set seed 2026" "generate u = runiform()" ///
    "bootstrap r(mean), reps(250): summarize price"
capture driftcheck code work.do, compare(work_ref)
assert _rc == 9
* changed reps only: a warning, no stop
mkdo work.do "version 16.1" "set rng mt64s" "set seed 2026" "generate u = runiform()" ///
    "bootstrap r(mean), reps(500): summarize price"
driftcheck code work.do, compare(work_ref)
assert r(warnings) == 1
* changed version only: a warning
mkdo work.do "version 18" "set rng mt64s" "set seed 2026" "generate u = runiform()" ///
    "bootstrap r(mean), reps(250): summarize price"
driftcheck code work.do, compare(work_ref)
assert r(warnings) == 1
* both: two warnings
mkdo work.do "version 18" "set rng mt64s" "set seed 2026" "generate u = runiform()" ///
    "bootstrap r(mean), reps(999): summarize price"
driftcheck code work.do, compare(work_ref)
assert r(warnings) == 2
* a seed added where the reference had none also counts as changed
mkdo nr.do "summarize price"
driftcheck code nr.do, freeze(nr_ref) replace
mkdo nr.do "set seed 3" "summarize price"
capture driftcheck code nr.do, compare(nr_ref)
assert _rc == 9

* Test codefile-10: compare against missing, unsigned, and edited references
* verifies r(601); unsigned stops unless allowunsigned; an edited reference stops even with allowunsigned nostop
capture driftcheck code full.do, compare(no_such_ref)
assert _rc == 601
preserve
use code_ref, clear
char _dta[datasignature_si]
save code_unsigned, replace
use code_ref, clear
replace seeds = "999"
save code_edited, replace
restore
capture driftcheck code full.do, compare(code_unsigned)
assert _rc == 9
capture driftcheck code full.do, compare(code_unsigned) nostop
assert _rc == 9
driftcheck code full.do, compare(code_unsigned) allowunsigned
assert r(warnings) == 0
capture driftcheck code full.do, compare(code_edited)
assert _rc == 9
capture driftcheck code full.do, compare(code_edited) allowunsigned nostop
assert _rc == 9

* Test codefile-11: missing, empty, comment-only, blank-line and space-in-name do-files
* verifies r(601), r(2000), and zero counts for files with no statements
capture driftcheck code no_such_file.do
assert _rc == 601
tempname fh
file open `fh' using empty.do, write text replace
file close `fh'
capture driftcheck code empty.do
assert _rc == 2000
mkdo onlycomm.do "* nothing here" "// set seed 1"
driftcheck code onlycomm.do
assert r(draws) == 0 & r(warnings) == 0
assert "`r(seeds)'" == ""
python: dc_write("blank.do", "<NL><NL><NL>")
driftcheck code blank.do
assert r(draws) == 0
mkdo "my code.do" "set seed 8" "generate u = rnormal()"
driftcheck code "my code.do", freeze("my code ref") replace
assert "`r(seeds)'" == "8"
confirm file "my code ref.dta"
driftcheck code "my code.do", compare("my code ref")
assert r(warnings) == 0 & r(draws) == 1

* Test codefile-12: data in memory is untouched by code and file, including on a stop
* verifies the data signature and _N before and after
sysuse auto, clear
datasignature
local sig0 "`r(datasignature)'"
driftcheck code full.do
capture driftcheck code noseed.do
driftcheck file full.do
datasignature
assert "`r(datasignature)'" == "`sig0'"
assert _N == 74

* Test codefile-13: log() for code writes hash-chained lines with the right fields
* verifies seq, check, reference, n (draws), statistic, status pass/warn/stop and the chain (Python)
capture erase checks.log
driftcheck code full.do, log(checks.log)
python: dc_chain("checks.log")
assert $CHAIN_OK == 1 & $NLINES == 1
assert "$F3" == "code" & "$F4" == "full.do" & "$F7" == "3"
assert "$F8" == "seeds=2026" & "$F9" == "pass"
assert "$F10" == "rng=mt64s version=16.1 reps=250"
assert "$F11" == "start"
driftcheck code work.do, compare(work_ref) log(checks.log)
python: dc_chain("checks.log")
assert $CHAIN_OK == 1 & $NLINES == 2 & "$F9" == "warn"
capture driftcheck code noseed.do, log(checks.log)
assert _rc == 9
python: dc_chain("checks.log")
assert $CHAIN_OK == 1 & $NLINES == 3 & "$F9" == "stop" & "$F8" == "seeds="
driftcheck code noseed.do, log(checks.log) nostop
python: dc_chain("checks.log")
assert $CHAIN_OK == 1 & $NLINES == 4 & "$F9" == "stop"

* ==============================================================================
* FILE
* ==============================================================================

* Test codefile-14: file without options: bytes and SHA-256 match Python, method sha256
* verifies r(bytes) r(hash) r(method) against os.path.getsize and hashlib; no r(same)
copy "$pkgroot/driftcheck_key.csv" key.csv, replace
driftcheck file key.csv
python: dc_hash("key.csv")
assert r(bytes) == $PYSIZE
assert "`r(hash)'" == "$PYH"
assert "`r(method)'" == "sha256"
assert missing(r(same))
copy "$pkgroot/driftcheck_rerun.csv" rerun.csv, replace
driftcheck file rerun.csv
python: dc_hash("rerun.csv")
assert r(bytes) == $PYSIZE & "`r(hash)'" == "$PYH"
* a binary file
sysuse auto, clear
save autobin, replace
driftcheck file autobin.dta
python: dc_hash("autobin.dta")
assert r(bytes) == $PYSIZE & "`r(hash)'" == "$PYH"

* Test codefile-15: file freeze writes a signed reference; replace needed to overwrite
* verifies the reference's file, bytes, crc (vs checksum), hash, method, note; r(602)
driftcheck file key.csv, freeze(key_file_ref)
confirm file key_file_ref.dta
python: dc_hash("key.csv")
quietly checksum key.csv
local crc0 = r(checksum)
preserve
use key_file_ref, clear
assert _N == 1
assert file == "key.csv" & bytes == $PYSIZE & crc == `crc0'
assert hash == "$PYH" & method == "sha256"
local n : char _dta[driftcheck_note]
assert "`n'" == "checksum of key.csv"
datasignature confirm
restore
capture driftcheck file key.csv, freeze(key_file_ref)
assert _rc == 602
driftcheck file key.csv, freeze(key_file_ref) replace
preserve
use key_file_ref, clear
datasignature confirm
assert hash == "$PYH"
restore

* Test codefile-16: check: same passes; a one-byte change stops unless allowchange or nostop
* verifies r(same), r(bytes) after the change, and rc for stop / allowchange / nostop
driftcheck file key.csv, check(key_file_ref)
assert r(same) == 1
python: dc_hash("key.csv")
local size0 = $PYSIZE
python: open("key.csv", "a").write("x")
capture driftcheck file key.csv, check(key_file_ref)
assert _rc == 9
driftcheck file key.csv, check(key_file_ref) allowchange
assert r(same) == 0
assert r(bytes) == `size0' + 1
python: dc_hash("key.csv")
assert "`r(hash)'" == "$PYH"
capture noisily driftcheck file key.csv, check(key_file_ref) nostop
assert _rc == 0
assert r(same) == 0
* restored file matches again
copy "$pkgroot/driftcheck_key.csv" key.csv, replace
driftcheck file key.csv, check(key_file_ref)
assert r(same) == 1
* freeze and check in one call
driftcheck file rerun.csv, freeze(rerun_ref) replace check(rerun_ref)
assert r(same) == 1

* Test codefile-17: first lines that look like error pages are refused at freeze and stop a plain check
* verifies r(9), no reference written, nostop does not lift the freeze refusal, any case
local i 0
foreach s in "<!doctype html>" "<HTML lang=en><body>" "404 Not Found" "Error 404: page missing" ///
    "ACCESS DENIED" "403 Forbidden" "429 Too Many Requests" "Rate limit exceeded, retry later" ///
    `"<?xml version="1.0"?>"' {
    local ++i
    mkdo bad`i'.csv `"`s'"' "id,value" "1,2"
    capture erase bad_ref`i'.dta
    capture driftcheck file bad`i'.csv, freeze(bad_ref`i')
    assert _rc == 9
    capture confirm file bad_ref`i'.dta
    assert _rc == 601
    capture driftcheck file bad`i'.csv, freeze(bad_ref`i') nostop
    assert _rc == 9
    capture driftcheck file bad`i'.csv
    assert _rc == 9
    capture driftcheck file bad`i'.csv, nostop
    assert _rc == 0
    python: dc_hash("bad`i'.csv")
    assert r(bytes) == $PYSIZE & "`r(hash)'" == "$PYH" & "`r(method)'" == "sha256"
}
assert `i' == 9
* only the first line is read: a data file with such words further down is fine
mkdo okdata.csv "id,status" "1,access denied" "2,404 not found"
driftcheck file okdata.csv, freeze(okdata_ref) replace
driftcheck file okdata.csv, check(okdata_ref)
assert r(same) == 1

* Test codefile-18: minsize() at the boundary, and an empty file
* verifies size == minsize passes, minsize + 1 stops and refuses freeze, nostop; empty file hash
python: dc_hash("key.csv")
local k = $PYSIZE
driftcheck file key.csv, minsize(`k')
assert r(bytes) == `k'
capture driftcheck file key.csv, minsize(`=`k' + 1')
assert _rc == 9
capture erase small_ref.dta
capture driftcheck file key.csv, minsize(`=`k' + 1') freeze(small_ref)
assert _rc == 9
capture confirm file small_ref.dta
assert _rc == 601
capture noisily driftcheck file key.csv, minsize(`=`k' + 1') nostop
assert _rc == 0
assert r(bytes) == `k'
driftcheck file key.csv, minsize(0)
assert r(bytes) == `k'
tempname fh
file open `fh' using empty.csv, write text replace
file close `fh'
driftcheck file empty.csv
assert r(bytes) == 0
assert "`r(hash)'" == "e3b0c44298fc1c149afbf4c8996fb92427ae41e4649b934ca495991b7852b855"
capture driftcheck file empty.csv, minsize(1)
assert _rc == 9

* Test codefile-19: missing file and missing, unsigned, or edited references
* verifies r(601); unsigned stops unless allowunsigned; edited stops even with allowunsigned allowchange nostop
capture driftcheck file no_such.csv
assert _rc == 601
capture driftcheck file key.csv, check(no_such_ref)
assert _rc == 601
preserve
use key_file_ref, clear
char _dta[datasignature_si]
save key_unsigned, replace
use key_file_ref, clear
replace bytes = bytes + 1
save key_edited, replace
restore
capture driftcheck file key.csv, check(key_unsigned)
assert _rc == 9
driftcheck file key.csv, check(key_unsigned) allowunsigned
assert r(same) == 1
capture driftcheck file key.csv, check(key_edited)
assert _rc == 9
capture driftcheck file key.csv, check(key_edited) allowunsigned allowchange nostop
assert _rc == 9

* Test codefile-20: a file name with spaces
* verifies freeze and check work and r(hash) matches Python
copy "$pkgroot/driftcheck_rerun.csv" "my data.csv", replace
driftcheck file "my data.csv", freeze("my data ref") replace
driftcheck file "my data.csv", check("my data ref")
assert r(same) == 1
python: dc_hash("my data.csv")
assert "`r(hash)'" == "$PYH"

* Test codefile-21: log() for file appends to the same chain as code
* verifies check, reference, n (bytes), statistic hash=<first 16>, status, method, and the chain
driftcheck file key.csv, check(key_file_ref) log(checks.log)
python: dc_hash("key.csv")
python: dc_chain("checks.log")
assert $CHAIN_OK == 1 & $NLINES == 5
assert "$F3" == "file" & "$F4" == "key.csv" & "$F7" == "$PYSIZE"
assert "$F8" == "hash=" + substr("$PYH", 1, 16)
assert "$F9" == "pass" & "$F10" == "sha256"
capture driftcheck file bad1.csv, log(checks.log)
assert _rc == 9
python: dc_chain("checks.log")
assert $CHAIN_OK == 1 & $NLINES == 6 & "$F9" == "stop" & "$F4" == "bad1.csv"

* ==============================================================================
* COVERAGE: options, branches, and returns not exercised above
* ==============================================================================

* Test codefile-22: code freeze() and compare() in one call; seed order; settings added since freeze
* verifies the code r() survive the inner freeze, an added rng stops, an added version or reps() warns
mkdo fc.do "set seed 11" "set seed 12" "generate u = runiform()"
driftcheck code fc.do, freeze(fc_ref) replace compare(fc_ref)
assert "`r(seeds)'" == "11 12" & r(draws) == 1 & r(warnings) == 0
assert "`r(rng)'" == "" & "`r(versions)'" == "" & "`r(reps)'" == ""
assert "`r(file)'" == "" & "`r(datasignature)'" == ""
python: dc_hash("fc.do")
assert "`r(hash)'" == "$PYH"
* same seeds in another order: the seed text changed, so it stops
mkdo fc.do "set seed 12" "set seed 11" "generate u = runiform()"
capture driftcheck code fc.do, compare(fc_ref)
assert _rc == 9
* rng added where the reference had none: stops; nostop returns the new rng
mkdo fc.do "set rng mt64" "set seed 11" "set seed 12" "generate u = runiform()"
capture driftcheck code fc.do, compare(fc_ref)
assert _rc == 9
capture noisily driftcheck code fc.do, compare(fc_ref) nostop
assert _rc == 0 & "`r(rng)'" == "mt64" & r(warnings) == 0
* version added: one warning, no stop
mkdo fc.do "version 17" "set seed 11" "set seed 12" "generate u = runiform()"
driftcheck code fc.do, compare(fc_ref)
assert r(warnings) == 1 & "`r(versions)'" == "17"
* reps() added: one warning; the bootstrap line is a second draw
mkdo fc.do "set seed 11" "set seed 12" "generate u = runiform()" ///
    "bootstrap r(mean), reps(50): summarize u"
driftcheck code fc.do, compare(fc_ref)
assert r(warnings) == 1 & r(draws) == 2 & "`r(reps)'" == "50"
* replace without freeze() changes nothing
driftcheck code fc.do, replace
assert r(draws) == 2 & r(warnings) == 0

* Test codefile-23: case, extra spaces, indented version, set rng default, several draws on one line
* verifies the parsed text is lower-cased, a line with three functions counts once, and r(warnings) 0
mkdo ws.do "    version 15.1" "SET   SEED   314" "set rng default" ///
    "generate u = runiform() + rnormal() + rt(3)" "generate v = RUNIFORM()" ///
    "generate w = 1"
driftcheck code ws.do
assert "`r(versions)'" == "15.1" & "`r(seeds)'" == "314" & "`r(rng)'" == "default"
assert r(draws) == 2 & r(warnings) == 0
local h "`r(hash)'"
python: dc_hash("ws.do")
assert "`h'" == "$PYH"

* Test codefile-24: the printed report for code
* verifies the hash prefix, "set seed: none", the first-draw line, the late-seed lines, and text changed/unchanged
mkdo rep.do "sysuse auto, clear" "generate u = runiform()" "set seed 4"
python: dc_hash("rep.do")
local p16 = substr("$PYH", 1, 16)
capture log close rpn
log using rpn.txt, text name(rpn) replace
driftcheck code rep.do, freeze(rep_ref) replace
driftcheck code rep.do, compare(rep_ref)
mkdo rep.do "* edited" "sysuse auto, clear" "generate u = runiform()" "set seed 4"
driftcheck code rep.do, compare(rep_ref)
driftcheck code noseed.do, nostop
log close rpn
python: dc_find("rpn.txt", "Do-file: rep.do (`p16'...)")
assert $FOUND == 2
python: dc_find("rpn.txt", "random draws:       1 lines, first on line 2")
assert $FOUND >= 3
python: dc_find("rpn.txt", "the first random draw (line 2) comes before")
assert $FOUND == 2
python: dc_find("rpn.txt", "the first set seed (line 3)")
assert $FOUND == 2
python: dc_find("rpn.txt", "the first random draw (line 3) comes before")
assert $FOUND == 1
python: dc_find("rpn.txt", "text is unchanged since the reference was frozen")
assert $FOUND == 1
python: dc_find("rpn.txt", "text changed since the reference was frozen")
assert $FOUND == 1
python: dc_find("rpn.txt", "set seed:           none")
assert $FOUND == 1
python: dc_find("rpn.txt", "draws random numbers but never sets a seed")
assert $FOUND == 1
python: dc_find("rpn.txt", "not stopping (nostop)")
assert $FOUND == 1

* Test codefile-25: a do-file in a subfolder; log() gets no line when a run errors before its check
* verifies the note and log use the base name, and r(601), r(2000), and an edited reference leave the log alone
capture mkdir sub
mkdo sub/p.do "set seed 5" "generate u = runiform()"
capture erase sub.log
driftcheck code sub/p.do, freeze(sub/p_ref) replace log(sub.log)
confirm file sub/p_ref.dta
preserve
use sub/p_ref, clear
local n : char _dta[driftcheck_note]
assert "`n'" == "code check of p.do"
assert seeds == "5" & draws == 1
restore
python: dc_chain("sub.log")
assert $CHAIN_OK == 1 & $NLINES == 1 & "$F4" == "p.do" & "$F9" == "pass"
capture driftcheck code no_such.do, log(sub.log)
assert _rc == 601
capture driftcheck code empty.do, log(sub.log)
assert _rc == 2000
capture driftcheck code full.do, compare(code_edited) log(sub.log)
assert _rc == 9
capture driftcheck code full.do, compare(code_unsigned) log(sub.log)
assert _rc == 9
python: dc_chain("sub.log")
assert $CHAIN_OK == 1 & $NLINES == 1
* an unsigned reference accepted with allowunsigned is logged
driftcheck code full.do, compare(code_unsigned) allowunsigned log(sub.log)
python: dc_chain("sub.log")
assert $CHAIN_OK == 1 & $NLINES == 2 & "$F4" == "full.do" & "$F9" == "pass"
* a reference name with another suffix is kept as given
driftcheck code sub/p.do, freeze(sub/p.ref) replace
confirm file sub/p.ref
capture confirm file sub/p.ref.dta
assert _rc == 601
driftcheck code sub/p.do, compare(sub/p.ref)
assert r(warnings) == 0

* Test codefile-26: syntax errors and option abbreviations
* verifies r(100) without a file name, r(198) for options of the other subcommand, and short option names
capture driftcheck code
assert _rc == 100
capture driftcheck file
assert _rc == 100
capture driftcheck code full.do, check(code_ref)
assert _rc == 198
capture driftcheck code full.do, minsize(5)
assert _rc == 198
capture driftcheck file key.csv, compare(key_file_ref)
assert _rc == 198
capture driftcheck file key.csv, minsize(abc)
assert _rc == 198
capture driftcheck codes full.do
assert _rc == 198
driftcheck code full.do, compare(code_unsigned) allowuns
assert r(warnings) == 0
python: dc_hash("key.csv")
driftcheck file key.csv, min($PYSIZE) check(key_unsigned) allowuns
assert r(same) == 1 & r(bytes) == $PYSIZE
copy key.csv key2.csv, replace
python: open("key2.csv", "a").write("y")
driftcheck file key2.csv, check(key_file_ref) allow
assert r(same) == 0 & r(bytes) == $PYSIZE + 1

* Test codefile-27: a reference of the wrong kind
* verifies a file reference given to code compare(), and a code reference given to file check(), stop with r(111) and leave the data alone
sysuse auto, clear
datasignature
local sig0 "`r(datasignature)'"
capture driftcheck code full.do, compare(key_file_ref)
assert _rc == 111
capture driftcheck file key.csv, check(code_ref)
assert _rc == 111
datasignature
assert "`r(datasignature)'" == "`sig0'"

* Test codefile-28: file check combinations with allowchange, nostop, and an error page
* verifies allowchange does not lift the error-page stop, and log status pass for allowed change, stop under nostop
mkdo pg.csv "id,value" "1,2"
driftcheck file pg.csv, freeze(pg_ref) replace
mkdo pg.csv "<!DOCTYPE html>" "<p>moved</p>"
capture driftcheck file pg.csv, check(pg_ref) allowchange
assert _rc == 9
capture noisily driftcheck file pg.csv, check(pg_ref) allowchange nostop
assert _rc == 0 & r(same) == 0
capture erase pg.log
mkdo pg.csv "id,value" "1,3"
driftcheck file pg.csv, check(pg_ref) allowchange log(pg.log)
assert r(same) == 0
python: dc_chain("pg.log")
assert $CHAIN_OK == 1 & $NLINES == 1 & "$F9" == "pass"
driftcheck file pg.csv, check(pg_ref) nostop log(pg.log)
assert r(same) == 0
python: dc_chain("pg.log")
assert $CHAIN_OK == 1 & $NLINES == 2 & "$F9" == "stop"
* a refused freeze writes no log line
capture driftcheck file bad1.csv, freeze(bad_x) log(pg.log)
assert _rc == 9
python: dc_chain("pg.log")
assert $NLINES == 2
* an allowunsigned on a signed reference changes nothing
mkdo pg.csv "id,value" "1,2"
driftcheck file pg.csv, check(pg_ref) allowunsigned
assert r(same) == 1
* nostop alone does not accept an unsigned reference
capture driftcheck file key.csv, check(key_unsigned) nostop
assert _rc == 9

* Test codefile-29: the first-line scan: CRLF, no final newline, BOM, leading spaces, the 300-character window
* verifies these error pages are caught, and a marker past character 300 of the first line is not read
python: dc_write("crlf.csv", "<html>\r\n<body>x</body>\r\n")
capture driftcheck file crlf.csv
assert _rc == 9
python: dc_write("nonl.csv", "404 Not Found")
capture driftcheck file nonl.csv
assert _rc == 9
python: open("bom.csv", "w", encoding="utf-8-sig").write("<!doctype html>\n<p>x</p>\n")
capture driftcheck file bom.csv
assert _rc == 9
mkdo sp.csv "     Access Denied" "x"
capture driftcheck file sp.csv
assert _rc == 9
* "<html" ends at character 300: caught; starts at character 297: past the window
python: dc_write("w300.csv", "a" * 295 + "<html" + "<NL>1,2<NL>")
capture driftcheck file w300.csv
assert _rc == 9
python: dc_write("w301.csv", "a" * 296 + "<html" + "<NL>1,2<NL>")
driftcheck file w301.csv
python: dc_hash("w301.csv")
assert r(bytes) == $PYSIZE & r(bytes) == 296 + 5 + 5
* the scan reads the first line only
mkdo second.csv "id,value" "<html>"
driftcheck file second.csv
python: dc_hash("second.csv")
assert "`r(hash)'" == "$PYH"

* Test codefile-30: minsize() values: negative, fractional, and one below the size
* verifies minsize(-5) and minsize(size - 0.5) pass and minsize(size + 0.5) stops
python: dc_hash("key.csv")
local k = $PYSIZE
driftcheck file key.csv, minsize(-5)
assert r(bytes) == `k'
driftcheck file key.csv, minsize(`=`k' - 0.5')
assert r(bytes) == `k'
capture driftcheck file key.csv, minsize(`=`k' + 0.5')
assert _rc == 9
driftcheck file key.csv, minsize(`=`k' - 1')
assert r(bytes) == `k'

* Test codefile-31: results do not depend on varabbrev or on variables in memory
* verifies identical r() with varabbrev on and data holding the ado's own variable names
clear
set obs 3
generate line = "set seed 999"
generate seedx = 1
generate hash2 = 2
generate byte draw = 1
set varabbrev on
driftcheck code full.do, compare(code_ref)
local s1 "`r(seeds)'"
local d1 = r(draws)
local h1 "`r(hash)'"
driftcheck file key.csv, check(key_file_ref)
local same1 = r(same)
set varabbrev off
driftcheck code full.do, compare(code_ref)
assert "`r(seeds)'" == "`s1'" & r(draws) == `d1' & "`r(hash)'" == "`h1'"
assert "`s1'" == "2026" & `d1' == 3
driftcheck file key.csv, check(key_file_ref)
assert r(same) == `same1' & `same1' == 1
assert _N == 3 & line[1] == "set seed 999"
confirm variable seedx hash2 draw, exact

* Test codefile-32: a do-file seeded only in a called file, or only in Python, still stops
* verifies the check reads text only (do/run lines are not followed), and Python seeds are notes not seeds
mkdo caller.do "do sub/p.do" "generate z = rnormal()"
capture driftcheck code caller.do
assert _rc == 9
driftcheck code caller.do, nostop
assert r(draws) == 1 & "`r(seeds)'" == "" & r(warnings) == 1
mkdo pyonly.do "python:" "import numpy as np" "rng = np.random.default_rng(1)" "end"
driftcheck code pyonly.do
assert r(draws) == 0 & "`r(seeds)'" == "" & r(warnings) == 0

* ==============================================================================
* Known ado bugs: the assertions below state the correct behavior
* ==============================================================================

* Test codefile-33: a variable named sample is not a random draw
* verifies a do-file with "generate byte sample = e(sample)" and "keep if sample" passes with r(draws) 0
* BUG: the sample command pattern matches a variable named sample, so the do-file stops with r(9)
mkdo samplevar.do "sysuse auto, clear" "regress price mpg" ///
    "generate byte sample = e(sample)" "keep if sample"
capture noisily driftcheck code samplevar.do
assert _rc == 0
driftcheck code samplevar.do, nostop
assert r(draws) == 0

* Test codefile-34: a seed given by a macro is kept as written, not expanded in the checking session
* verifies r(seeds) holds the literal macro text, and a changed macro name is caught by compare
* BUG: set seed `sa' returns r(seeds) "" (and $myseed returns the session's value), so a changed seed is missed
python: dc_write("mseed.do", "local sa 1<NL>set seed <BT>sa'<NL>generate u = runiform()<NL>")
driftcheck code mseed.do, freeze(mseed_ref) replace
mata: st_numscalar("okseed", st_global("r(seeds)") == char(96) + "sa'")
assert scalar(okseed) == 1
python: dc_write("mseed.do", "local sb 2<NL>set seed <BT>sb'<NL>generate u = runiform()<NL>")
capture driftcheck code mseed.do, compare(mseed_ref)
assert _rc == 9
global myseed 777
python: dc_write("gseed.do", "set seed <DOL>myseed<NL>generate u = runiform()<NL>")
driftcheck code gseed.do
mata: st_numscalar("okseed", st_global("r(seeds)") == char(36) + "myseed")
assert scalar(okseed) == 1

* Test codefile-35: a tab-indented comment is a comment
* verifies a commented-out seed indented with a tab does not count, so the unseeded draw stops
* BUG: strtrim() keeps the leading tab, so the comment line is read as set seed 1 and the run passes
python: dc_write("tabcomm.do", "<TAB>* set seed 1<NL>generate u = runiform()<NL>")
capture driftcheck code tabcomm.do
assert _rc == 9
driftcheck code tabcomm.do, nostop
assert "`r(seeds)'" == ""

* Test codefile-36: tabs count as white space under the version this battery runs (16.0)
* verifies a tab-indented set seed is found and a tab before a trailing // starts a comment
* BUG: the patterns write tabs as \t inside [ ], which Stata's regex reads as a tab only
* under version 18 or later; under version 16 or 17 a tab is not white space
python: dc_write("tabseed.do", "forvalues i = 1/2 {<NL><TAB>set seed 1<NL><TAB>generate u<BT>i' = runiform()<NL>}<NL>")
capture noisily driftcheck code tabseed.do
assert _rc == 0
driftcheck code tabseed.do, nostop
assert "`r(seeds)'" == "1"
python: dc_write("tabtrail.do", "set seed 1<NL>generate y = 1<TAB>// runiform() set seed 4<NL>")
driftcheck code tabtrail.do
assert "`r(seeds)'" == "1"
assert r(draws) == 0

* Test codefile-37: a /* */ block comment is a comment
* verifies a seed inside a block comment (on one line or across lines) does not count, so the unseeded draw stops
* BUG: block comments are not stripped, so a commented-out set seed counts and the unseeded do-file passes
mkdo blk1.do "/* set seed 1 */" "generate u = runiform()"
capture driftcheck code blk1.do
assert _rc == 9
mkdo blk2.do "/*" "set seed 1" "*/" "generate u = runiform()"
capture driftcheck code blk2.do
assert _rc == 9
driftcheck code blk2.do, nostop
assert "`r(seeds)'" == ""

display as result "BATTERY codefile PASSED"
