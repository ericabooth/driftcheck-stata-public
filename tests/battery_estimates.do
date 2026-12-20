* ==============================================================================
* battery_estimates.do: test battery for driftcheck estimates (freeze and compare)
* Covers regress, logit, poisson, a non-converged ml and logit, bootstrap, and a
* hand-built svy design; the options tolerance() seratio() level() list()
* nostop allowunsigned log(), and freeze note() replace; each detection rule
* (coefficients, SE ratio, sign, significance, N, log likelihood, convergence,
* terms added or dropped); the condition number of V; and the error paths.
* Expected counts come from an independent Mata reimplementation that matches
* terms by name, p-values from normal(), and eigenvalues from symeigen and svd.
* Run from any scratch directory:
*   stata-mp -b do battery_estimates.do "<package folder>"
* Judge by the log: it ends with "BATTERY estimates PASSED", and it has no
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
global dcw "`tf'_estimates"
mkdir "$dcw"
cd "$dcw"

* ==============================================================================
* helpers
* ==============================================================================

* fakeest: post hand-made estimation results (b, V, N, ll, converged, cmd)
capture program drop fakeest
program define fakeest, eclass
    syntax , B(name) V(name) [N(integer 100) LL(real -999999) CONV(real -9) CMD(string)]
    tempname bb VV
    matrix `bb' = `b'
    matrix `VV' = `v'
    ereturn post `bb' `VV', obs(`n')
    if "`cmd'" == "" local cmd "fakeest"
    ereturn local cmd "`cmd'"
    if `ll' != -999999 ereturn scalar ll = `ll'
    if `conv' != -9 ereturn scalar converged = `conv'
end

* mkmat2: build a 1 x k row vector and a k x k diagonal V from lists
*   mkmat2 bname Vname, names(a b c) b(1 2 3) se(.5 .5 .5)
capture program drop mkmat2
program define mkmat2
    syntax namelist(min=2 max=2), NAMES(string) B(numlist) SE(numlist)
    gettoken bn vn : namelist
    local vn = trim("`vn'")
    local k : word count `names'
    matrix `bn' = J(1, `k', 0)
    matrix `vn' = J(`k', `k', 0)
    forvalues i = 1/`k' {
        matrix `bn'[1, `i'] = `: word `i' of `b''
        local s : word `i' of `se'
        matrix `vn'[`i', `i'] = `s'^2
    }
    matrix colnames `bn' = `names'
    matrix colnames `vn' = `names'
    matrix rownames `vn' = `names'
end

* log close clears r(), so the tests hold r() across it with _return hold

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

* ledgerlast: fields of the last entry of a driftcheck log
capture program drop ledgerlast
program define ledgerlast, rclass
    args fn
    tempname fh
    local n 0
    file open `fh' using `"`fn'"', read text
    file read `fh' line
    while r(eof) == 0 {
        if substr(`"`macval(line)'"', 1, 1) != "#" & `"`macval(line)'"' != "" {
            local last `"`macval(line)'"'
            local ++n
        }
        file read `fh' line
    }
    file close `fh'
    mata: _bt_split(st_local("last"))
    return scalar entries = `n'
    return scalar nfields = `nf'
    forvalues i = 1/`nf' {
        return local f`i' `"`f`i''"'
    }
end

mata:
void _bt_split(string scalar line)
{
    string rowvector t
    real scalar i
    t = ustrsplit(line, char(9))
    st_local("nf", strofreal(cols(t)))
    for (i = 1; i <= cols(t); i++) st_local("f" + strofreal(i), t[i])
}

string colvector _bt_names(string scalar m)
{
    string matrix s
    real scalar i
    string colvector out
    s = st_matrixcolstripe(m)
    out = J(rows(s), 1, "")
    for (i = 1; i <= rows(s); i++) {
        out[i] = (s[i, 1] == "" | s[i, 1] == "_") ? s[i, 2] : s[i, 1] + ":" + s[i, 2]
    }
    return(out)
}

// independent expected counts: terms matched by name in a loop (no merge),
// significance by two-sided p-value against alpha, Jaccard over all terms
void _bt_expect(string scalar b0n, string scalar V0n, string scalar b1n,
    string scalar V1n, real scalar tol, real scalar sr, real scalar lev)
{
    string colvector n0, n1, all
    real rowvector b0, b1
    real colvector s0, s1
    real scalar i, j, m, nb, nse, nsign, nsig, matched, alpha, p0, p1
    real scalar inboth, ineither, nz0, nz1, maxdev
    n0 = _bt_names(b0n); n1 = _bt_names(b1n)
    b0 = st_matrix(b0n); b1 = st_matrix(b1n)
    s0 = sqrt(diagonal(st_matrix(V0n))); s1 = sqrt(diagonal(st_matrix(V1n)))
    alpha = 1 - lev / 100
    nb = nse = nsign = nsig = matched = 0
    maxdev = 0
    for (i = 1; i <= rows(n0); i++) {
        m = 0
        for (j = 1; j <= rows(n1); j++) if (n1[j] == n0[i]) m = j
        if (m == 0) continue
        matched++
        if (abs(b1[m] - b0[i]) > tol * max((1, abs(b0[i])))) nb++
        if (s0[i] > 0) {
            if (abs(s1[m] / s0[i] - 1) > sr) nse++
            if (abs(s1[m] / s0[i] - 1) > maxdev) maxdev = abs(s1[m] / s0[i] - 1)
        }
        if (b0[i] != 0 & b1[m] != 0 & sign(b0[i]) != sign(b1[m])) nsign++
        if (s0[i] > 0 & s1[m] > 0) {
            p0 = 2 * normal(-abs(b0[i] / s0[i]))
            p1 = 2 * normal(-abs(b1[m] / s1[m]))
            if ((p0 < alpha) != (p1 < alpha)) nsig++
        }
    }
    all = uniqrows(n0 \ n1)
    inboth = ineither = 0
    for (i = 1; i <= rows(all); i++) {
        nz0 = nz1 = 0
        for (j = 1; j <= rows(n0); j++) if (n0[j] == all[i] & b0[j] != 0) nz0 = 1
        for (j = 1; j <= rows(n1); j++) if (n1[j] == all[i] & b1[j] != 0) nz1 = 1
        inboth = inboth + (nz0 & nz1)
        ineither = ineither + (nz0 | nz1)
    }
    st_local("e_nb", strofreal(nb))
    st_local("e_nse", strofreal(nse))
    st_local("e_nsign", strofreal(nsign))
    st_local("e_nsig", strofreal(nsig))
    st_local("e_unm", strofreal(rows(n0) - matched + rows(n1) - matched))
    st_local("e_jac", strofreal(ineither ? inboth / ineither : 1, "%21.0g"))
    st_local("e_maxdev", strofreal(maxdev, "%21.0g"))
}
end

* expect: run the independent calculation against reference matrices B0 V0
* and the current e(b) e(V); leaves e_* in globals
capture program drop expect
program define expect
    syntax [, TOLerance(real 1e-6) SEratio(real 0.10) LEVel(real -1)]
    if `level' == -1 local level = c(level)
    tempname b1 V1
    matrix `b1' = e(b)
    matrix `V1' = e(V)
    mata: _bt_expect("B0", "V0", "`b1'", "`V1'", `tolerance', `seratio', `level')
    foreach s in nb nse nsign nsig unm jac maxdev {
        global e_`s' `e_`s''
    }
end

* checkr: the r() results of driftcheck estimates equal the expected ones
capture program drop checkr
program define checkr
    assert r(N_terms_outside) == $e_nb
    assert r(N_se_outside) == $e_nse
    assert r(sign_changes) == $e_nsign
    assert r(sig_changes) == $e_nsig
    assert r(terms_unmatched) == $e_unm
    assert reldif(r(jaccard), $e_jac) < 1e-12
end

* indcond: condition number of e(V) from symeigen and from svd
capture program drop indcond
program define indcond, rclass
    tempname V X L U W Q
    matrix `V' = e(V)
    matrix symeigen `X' `L' = `V'
    local mx .
    local mn .
    forvalues i = 1/`=colsof(`L')' {
        local l = `L'[1, `i']
        if `l' > 0 {
            local mx = cond(`mx' == ., `l', max(`mx', `l'))
            local mn = cond(`mn' == ., `l', min(`mn', `l'))
        }
    }
    return scalar eig = `mx' / `mn'
    matrix svd `U' `W' `Q' = `V'
    local mx .
    local mn .
    forvalues i = 1/`=colsof(`W')' {
        local l = `W'[1, `i']
        if `l' > 1e-300 {
            local mx = cond(`mx' == ., `l', max(`mx', `l'))
            local mn = cond(`mn' == ., `l', min(`mn', `l'))
        }
    }
    return scalar svd = `mx' / `mn'
end

* refchar: read the characteristics and contents of a frozen estimates reference
* without disturbing the data or e() in memory (a frame holds the file)
capture program drop refchar
program define refchar, rclass
    args file
    capture frame drop _bt_ref
    frame create _bt_ref
    frame _bt_ref {
        quietly use `"`file'"', clear
        foreach c in cmd N ll converged ic cond note frozen {
            local v : char _dta[driftcheck_`c']
            return local `c' `"`v'"'
        }
        return scalar rows = _N
    }
end

* ==============================================================================
* Test estimates-1: regress freeze writes the reference file and its contents
* Verified: file exists; rows = k; b and se equal e(b) and sqrt(diag(e(V)));
* the stored cmd, N, ll, converged, ic, and condition number equal e()
* ==============================================================================
display as text "{hline 70}"
display as text "TEST estimates-1: regress freeze"
sysuse auto, clear
regress price mpg weight foreign
matrix B0 = e(b)
matrix V0 = e(V)
local ll0 = e(ll)
driftcheck estimates freeze using est_reg, note("price model, reviewed")
assert "`r(file)'" == "est_reg.dta"
assert `"`r(note)'"' == "price model, reviewed"
assert "`r(frozen)'" != ""
assert "`r(datasignature)'" != ""
confirm file est_reg.dta
* e() is still in memory and the data are untouched
assert "`e(cmd)'" == "regress"
assert _N == 74
refchar est_reg.dta
assert r(rows) == 4
assert "`r(cmd)'" == "regress"
assert "`r(N)'" == "74"
assert reldif(real("`r(ll)'"), `ll0') < 1e-14
assert "`r(converged)'" == "."
assert "`r(ic)'" == "."
assert `"`r(note)'"' == "price model, reviewed"
local cref = real("`r(cond)'")
indcond
assert reldif(`cref', r(eig)) < 1e-6
assert reldif(`cref', r(svd)) < 1e-6
frame _bt_ref {
    assert term[1] == "mpg" & term[2] == "weight" & term[3] == "foreign" & term[4] == "_cons"
    forvalues i = 1/4 {
        assert reldif(b[`i'], B0[1, `i']) < 1e-15
        assert reldif(se[`i'], sqrt(V0[`i', `i'])) < 1e-15
    }
}
frame drop _bt_ref

* ==============================================================================
* Test estimates-2: the same regress passes; r() all zero; cond_now matches Mata
* Verified: rc 0, every count 0, jaccard 1, r(cond_now) equals symeigen and svd
* (within 1e-6: a condition number near 2e9 carries about 1e-7 rounding)
* ==============================================================================
display as text "{hline 70}"
display as text "TEST estimates-2: identical rerun passes"
regress price mpg weight foreign
driftcheck estimates using est_reg
assert r(N_terms_outside) == 0
assert r(N_se_outside) == 0
assert r(sign_changes) == 0
assert r(sig_changes) == 0
assert r(terms_unmatched) == 0
assert r(jaccard) == 1
local cnow = r(cond_now)
indcond
assert reldif(`cnow', r(eig)) < 1e-6
assert reldif(`cnow', r(svd)) < 1e-6
* freeze with the .dta suffix given, and freeze over an existing file
capture driftcheck estimates freeze using est_reg
assert _rc == 602
capture driftcheck estimates freeze using est_reg.dta
assert _rc == 602
driftcheck estimates freeze using est_reg.dta, replace
assert "`r(file)'" == "est_reg.dta"
assert `"`r(note)'"' == ""
refchar est_reg.dta
assert `"`r(note)'"' == ""
frame drop _bt_ref
driftcheck estimates using est_reg
assert r(N_terms_outside) == 0

* ==============================================================================
* Test estimates-3: term order and varabbrev-sensitive names do not matter
* Verified: x, x2, x10 and factor terms are matched by full name, not position
* ==============================================================================
display as text "{hline 70}"
display as text "TEST estimates-3: term matching by full name"
clear
set obs 300
set seed 20261220
generate x = rnormal()
generate x2 = rnormal()
generate x10 = rnormal()
generate byte grp = 1 + mod(_n, 3)
label define grpl 1 "one" 2 "two" 3 "three"
label values grp grpl
generate y = 1 + 0.5*x - 0.3*x2 + 0.2*x10 + 0.4*(grp == 2) + rnormal()
regress y x x2 x10 i.grp
matrix B0 = e(b)
matrix V0 = e(V)
driftcheck estimates freeze using est_abbrev, replace
* the same model with the terms in another order
regress y x10 i.grp x2 x
expect
driftcheck estimates using est_abbrev
checkr
assert r(N_terms_outside) == 0 & r(terms_unmatched) == 0
* an interaction model: names like 2.grp#c.x
regress y c.x##i.grp x2
driftcheck estimates freeze using est_inter, replace
regress y x2 c.x##i.grp
driftcheck estimates using est_inter
assert r(N_terms_outside) == 0 & r(terms_unmatched) == 0

* ==============================================================================
* Test estimates-4: coefficient outside tolerance (real model, default and wider)
* Verified: adding 0.001*mpg to price moves only b_mpg by 0.001; outside the
* default tolerance (1e-6 relative), inside tolerance(1e-3); stop gives r(9)
* ==============================================================================
display as text "{hline 70}"
display as text "TEST estimates-4: tolerance()"
sysuse auto, clear
regress price mpg weight foreign
matrix B0 = e(b)
matrix V0 = e(V)
driftcheck estimates freeze using est_tol, replace
generate double price2 = price + 0.001*mpg
regress price2 mpg weight foreign
* independent: the mpg coefficient moved by 0.001, the SEs did not move
assert abs(_b[mpg] - B0[1, 1] - 0.001) < 1e-8
expect
assert $e_nb == 1
capture driftcheck estimates using est_tol
assert _rc == 9
driftcheck estimates using est_tol, nostop
checkr
assert r(N_terms_outside) == 1
assert r(N_se_outside) == 0
expect, tolerance(1e-3)
assert $e_nb == 0
driftcheck estimates using est_tol, tolerance(1e-3)
checkr
* the tolerance is relative above |b| = 1: 0.001 / |b_mpg| is the breakpoint
local brk = 0.001 / abs(B0[1, 1])
capture driftcheck estimates using est_tol, tolerance(`=`brk' * 0.9')
assert _rc == 9
driftcheck estimates using est_tol, tolerance(`=`brk' * 1.1')
assert r(N_terms_outside) == 0

* ==============================================================================
* Test estimates-5: tolerance boundaries with exact binary values; zero values
* Verified: |diff| == tol*max(1,|b_ref|) is inside, just above is outside;
* b_ref = 0 uses an absolute tolerance; a zero coefficient is never a sign change
* ==============================================================================
display as text "{hline 70}"
display as text "TEST estimates-5: tolerance boundary and zero values"
mkmat2 B0 V0, names(a b z) b(0.5 4 0) se(1 1 1)
fakeest, b(B0) v(V0)
driftcheck estimates freeze using est_bnd, replace
* a: 0.5 -> 0.75 (diff 0.25, scale 1); b: 4 -> 5 (diff 1, scale 4); z: 0 -> 1e-7
mkmat2 B1 V1, names(a b z) b(0.75 5 1e-7) se(1 1 1)
fakeest, b(B1) v(V1)
driftcheck estimates using est_bnd, tolerance(0.25)
assert r(N_terms_outside) == 0
assert r(sign_changes) == 0
capture driftcheck estimates using est_bnd, tolerance(0.24)
assert _rc == 9
driftcheck estimates using est_bnd, tolerance(0.24) nostop
expect, tolerance(0.24)
checkr
assert r(N_terms_outside) == 2
* z alone: 0 -> 1e-7 is inside the default 1e-6; 0 -> 2e-6 is outside
mkmat2 B1 V1, names(a b z) b(0.5 4 1e-7) se(1 1 1)
fakeest, b(B1) v(V1)
driftcheck estimates using est_bnd
assert r(N_terms_outside) == 0
mkmat2 B1 V1, names(a b z) b(0.5 4 -2e-6) se(1 1 1)
fakeest, b(B1) v(V1)
driftcheck estimates using est_bnd, nostop
expect
checkr
assert r(N_terms_outside) == 1
assert r(sign_changes) == 0
* a coefficient that becomes exactly zero: outside tolerance, no sign change
mkmat2 B1 V1, names(a b z) b(0 4 0) se(1 1 1)
fakeest, b(B1) v(V1)
driftcheck estimates using est_bnd, nostop
expect
checkr
assert r(N_terms_outside) == 1 & r(sign_changes) == 0
* Jaccard over nonzero terms: a is nonzero in the reference only; z is zero
* in both; so 1 of 2 nonzero terms are shared
assert reldif(r(jaccard), 0.5) < 1e-12

* ==============================================================================
* Test estimates-6: seratio() boundary and default; se_ref = 0 never counts
* Verified: |se/se_ref - 1| == seratio is inside; just above is outside;
* default 0.10; robust SEs on a real regress against the independent count
* ==============================================================================
display as text "{hline 70}"
display as text "TEST estimates-6: seratio()"
mkmat2 B0 V0, names(a b c) b(1 1 1) se(1 1 0)
fakeest, b(B0) v(V0)
driftcheck estimates freeze using est_se, replace
mkmat2 B1 V1, names(a b c) b(1 1 1) se(1.125 0.875 5)
fakeest, b(B1) v(V1)
driftcheck estimates using est_se, seratio(0.125)
assert r(N_se_outside) == 0
capture driftcheck estimates using est_se, seratio(0.12)
assert _rc == 9
driftcheck estimates using est_se, seratio(0.12) nostop
expect, seratio(0.12)
checkr
assert r(N_se_outside) == 2
* default 0.10: a 9% change passes, an 11% change stops
mkmat2 B1 V1, names(a b c) b(1 1 1) se(1.09 0.92 0)
fakeest, b(B1) v(V1)
driftcheck estimates using est_se
assert r(N_se_outside) == 0
mkmat2 B1 V1, names(a b c) b(1 1 1) se(1.11 1 0)
fakeest, b(B1) v(V1)
capture driftcheck estimates using est_se
assert _rc == 9
* a real model: robust SEs against the classical ones
sysuse auto, clear
regress price mpg weight foreign
matrix B0 = e(b)
matrix V0 = e(V)
driftcheck estimates freeze using est_rob, replace
regress price mpg weight foreign, vce(robust)
foreach s in 0.05 0.10 0.30 1 {
    expect, seratio(`s')
    driftcheck estimates using est_rob, seratio(`s') nostop
    checkr
}
* the largest SE change found by Mata is the breakpoint
expect
local md = $e_maxdev
assert `md' > 0
capture driftcheck estimates using est_rob, seratio(`=`md' * 0.999')
assert _rc == 9
driftcheck estimates using est_rob, seratio(`=`md' * 1.001')
assert r(N_se_outside) == 0

* ==============================================================================
* Test estimates-7: sign changes and significance crossings warn, do not stop
* Verified: counts against p-values from normal(); level() default c(level),
* level(90), level(99), set level; status "warn" in the log
* ==============================================================================
display as text "{hline 70}"
display as text "TEST estimates-7: sign and significance, level()"
* a: z = 2 -> 1.923 (crosses 1.96, not 1.645 or 2.576)
* b: +0.001 -> -0.001 with SE 1 (sign change, never significant)
* c: z = 3 -> 1.7 (crosses 1.96 and 2.576, not 1.645)
mkmat2 B0 V0, names(a b c) b(1 0.001 3) se(0.5 1 1)
fakeest, b(B0) v(V0)
driftcheck estimates freeze using est_sig, replace
mkmat2 B1 V1, names(a b c) b(1 -0.001 3) se(0.52 1 1.7647058823529411)
fakeest, b(B1) v(V1)
* coefficient b moves by 0.002 and c's SE by 76%; widen tolerance and seratio
* so the sign and significance checks are isolated
local wide tolerance(0.01) seratio(1)
capture erase sig.log
driftcheck estimates using est_sig, `wide' log(sig.log)
expect, tolerance(0.01) seratio(1)
checkr
assert r(sign_changes) == 1
assert r(sig_changes) == 2
ledgerlast sig.log
assert "`r(f9)'" == "warn"
driftcheck estimates using est_sig, `wide' level(90)
expect, tolerance(0.01) seratio(1) level(90)
checkr
assert r(sig_changes) == 0
driftcheck estimates using est_sig, `wide' level(99)
expect, tolerance(0.01) seratio(1) level(99)
checkr
assert r(sig_changes) == 1
* the default follows set level
set level 90
driftcheck estimates using est_sig, `wide'
assert r(sig_changes) == 0
set level 95
driftcheck estimates using est_sig, `wide'
assert r(sig_changes) == 2
capture driftcheck estimates using est_sig, level(101)
assert _rc == 198
capture driftcheck estimates using est_sig, level(5)
assert _rc == 198
* no sign or significance change gives status pass
fakeest, b(B0) v(V0)
driftcheck estimates using est_sig, log(sig.log)
ledgerlast sig.log
assert "`r(f9)'" == "pass"
assert r(entries) == 2

* ==============================================================================
* Test estimates-8: a different N stops on its own
* Verified: same b and V, N 100 -> 99 stops with r(9); nostop gives rc 0 and
* zero coefficient and SE counts; a real poisson on a subsample stops
* ==============================================================================
display as text "{hline 70}"
display as text "TEST estimates-8: N"
mkmat2 B0 V0, names(a b) b(1 2) se(0.1 0.2)
fakeest, b(B0) v(V0) n(100)
driftcheck estimates freeze using est_n, replace
refchar est_n.dta
assert "`r(N)'" == "100"
frame drop _bt_ref
fakeest, b(B0) v(V0) n(99)
capture driftcheck estimates using est_n
assert _rc == 9
driftcheck estimates using est_n, nostop
assert r(N_terms_outside) == 0 & r(N_se_outside) == 0 & r(terms_unmatched) == 0
fakeest, b(B0) v(V0) n(100)
driftcheck estimates using est_n
* poisson
sysuse auto, clear
poisson rep78 mpg
assert e(N) == 69
assert e(converged) == 1
local llp = e(ll)
local icp = e(ic)
matrix B0 = e(b)
matrix V0 = e(V)
driftcheck estimates freeze using est_pois, replace
refchar est_pois.dta
assert "`r(cmd)'" == "poisson"
assert "`r(converged)'" == "1"
assert "`r(ic)'" == "`icp'"
assert reldif(real("`r(ll)'"), `llp') < 1e-14
frame drop _bt_ref
poisson rep78 mpg
driftcheck estimates using est_pois
assert r(N_terms_outside) == 0
local cn = r(cond_now)
indcond
assert reldif(`cn', r(eig)) < 1e-6
poisson rep78 mpg if foreign == 0
capture driftcheck estimates using est_pois
assert _rc == 9

* ==============================================================================
* Test estimates-9: a log likelihood change alone is shown, and does not stop
* Verified: the documented stop rules do not include ll; the output prints the
* reference and current ll; a missing ll (svy, fake) suppresses the line
* ==============================================================================
display as text "{hline 70}"
display as text "TEST estimates-9: log likelihood"
mkmat2 B0 V0, names(a b) b(1 2) se(0.1 0.2)
fakeest, b(B0) v(V0) ll(-123.5)
driftcheck estimates freeze using est_ll, replace
refchar est_ll.dta
assert "`r(ll)'" == "-123.5"
frame drop _bt_ref
fakeest, b(B0) v(V0) ll(-130.25)
capture log close _bt
log using ll_out.txt, text replace name(_bt)
driftcheck estimates using est_ll
_return hold _btr
log close _bt
_return restore _btr
filehas ll_out.txt "log likelihood:"
assert r(n) == 1
filehas ll_out.txt "-123.5"
assert r(n) == 1
filehas ll_out.txt "-130.25"
assert r(n) == 1
* no ll at freeze: the line is not shown
fakeest, b(B0) v(V0)
driftcheck estimates freeze using est_noll, replace
refchar est_noll.dta
assert "`r(ll)'" == "."
frame drop _bt_ref
log using ll_out2.txt, text replace name(_bt)
driftcheck estimates using est_noll
_return hold _btr
log close _bt
_return restore _btr
filehas ll_out2.txt "log likelihood:"
assert r(n) == 0

* ==============================================================================
* Test estimates-10: convergence flag (fake results and real logit and ml)
* Verified: converged 1 -> 0 stops even with identical b and V; 0 -> 1 and
* . -> 0 do not stop; logit and ml with iterate(1) give e(converged) == 0
* ==============================================================================
display as text "{hline 70}"
display as text "TEST estimates-10: convergence"
mkmat2 B0 V0, names(a b) b(1 2) se(0.1 0.2)
fakeest, b(B0) v(V0) conv(1)
driftcheck estimates freeze using est_conv1, replace
fakeest, b(B0) v(V0) conv(0)
capture driftcheck estimates using est_conv1
assert _rc == 9
capture erase conv.log
driftcheck estimates using est_conv1, nostop log(conv.log)
ledgerlast conv.log
assert "`r(f9)'" == "stop"
fakeest, b(B0) v(V0) conv(1)
driftcheck estimates using est_conv1
* 0 at freeze, 1 now: no stop
fakeest, b(B0) v(V0) conv(0)
driftcheck estimates freeze using est_conv0, replace
fakeest, b(B0) v(V0) conv(1)
driftcheck estimates using est_conv0
* no flag at freeze (regress-like), 0 now: no stop
fakeest, b(B0) v(V0)
driftcheck estimates freeze using est_convm, replace
fakeest, b(B0) v(V0) conv(0)
driftcheck estimates using est_convm
* real logit
sysuse auto, clear
logit foreign mpg weight
assert e(converged) == 1
local icl = e(ic)
driftcheck estimates freeze using est_logit, replace
refchar est_logit.dta
assert "`r(converged)'" == "1"
assert "`r(ic)'" == "`icl'"
frame drop _bt_ref
logit foreign mpg weight
driftcheck estimates using est_logit
assert r(N_terms_outside) == 0
local cn = r(cond_now)
indcond
assert reldif(`cn', r(eig)) < 1e-6
logit foreign mpg weight, iterate(1)
assert e(converged) == 0
* the convergence flag alone stops, even with huge tolerance and seratio
capture driftcheck estimates using est_logit, tolerance(1e9) seratio(1e9)
assert _rc == 9
* freeze the non-converged logit: a converged rerun does not stop by the flag
driftcheck estimates freeze using est_logit1, replace
refchar est_logit1.dta
assert "`r(converged)'" == "0"
assert "`r(ic)'" == "1"
frame drop _bt_ref
logit foreign mpg weight
driftcheck estimates using est_logit1, tolerance(1e9) seratio(1e9)
* the converged coefficients differ from the one-iteration ones: stop
capture driftcheck estimates using est_logit1
assert _rc == 9
* ml with a user evaluator
capture program drop bt_probit
program define bt_probit
    args lnf xb
    quietly replace `lnf' = ln(normal(`xb')) if $ML_y1 == 1
    quietly replace `lnf' = ln(normal(-`xb')) if $ML_y1 == 0
end
ml model lf bt_probit (foreign = mpg weight)
ml maximize, iterate(1)
assert e(converged) == 0
assert "`e(cmd)'" == "ml"
driftcheck estimates freeze using est_ml1, replace
ml model lf bt_probit (foreign = mpg weight)
ml maximize
assert e(converged) == 1
local llml = e(ll)
matrix B0 = e(b)
matrix V0 = e(V)
driftcheck estimates using est_ml1, tolerance(1e9) seratio(1e9)
driftcheck estimates freeze using est_ml, replace
refchar est_ml.dta
assert reldif(real("`r(ll)'"), `llml') < 1e-14
frame drop _bt_ref
ml model lf bt_probit (foreign = mpg weight)
ml maximize, iterate(1)
capture driftcheck estimates using est_ml, tolerance(1e9) seratio(1e9)
assert _rc == 9

* ==============================================================================
* Test estimates-11: bootstrap: same seed passes exactly; another seed moves SEs
* Verified: coefficients equal; the SE breakpoint from Mata separates stop/pass
* ==============================================================================
display as text "{hline 70}"
display as text "TEST estimates-11: bootstrap"
sysuse auto, clear
bootstrap _b, reps(25) seed(2026) nodots: regress price mpg weight
assert "`e(prefix)'" == "bootstrap"
matrix B0 = e(b)
matrix V0 = e(V)
driftcheck estimates freeze using est_bs, replace
bootstrap _b, reps(25) seed(2026) nodots: regress price mpg weight
driftcheck estimates using est_bs, tolerance(0) seratio(0)
assert r(N_terms_outside) == 0 & r(N_se_outside) == 0
local cn = r(cond_now)
indcond
assert reldif(`cn', r(eig)) < 1e-6
bootstrap _b, reps(25) seed(999) nodots: regress price mpg weight
expect
driftcheck estimates using est_bs, nostop
checkr
local md = $e_maxdev
assert `md' > 0
assert r(N_terms_outside) == 0
capture driftcheck estimates using est_bs, seratio(`=`md' * 0.999')
assert _rc == 9
driftcheck estimates using est_bs, seratio(`=`md' * 1.001')
assert r(N_se_outside) == 0

* ==============================================================================
* Test estimates-12: svy on a hand-built design (strata, PSUs, pweights)
* Verified: svy regress and svy logit freeze and pass; the same point estimates
* without the design move the SEs, counted as Mata counts; no ll line for svy
* ==============================================================================
display as text "{hline 70}"
display as text "TEST estimates-12: svy"
clear
set obs 400
set seed 4242
generate st = ceil(_n / 100)
generate psu = ceil(_n / 10)
generate double w = 1 + 3 * runiform()
generate double u = rnormal() if mod(_n - 1, 10) == 0
replace u = u[_n - 1] if missing(u)
generate double x = rnormal() + u
generate double y = 1 + 0.5 * x + u + rnormal()
generate byte yb = y > 1
svyset psu [pweight = w], strata(st)
svy: regress y x
matrix B0 = e(b)
matrix V0 = e(V)
local Nsvy = e(N)
driftcheck estimates freeze using est_svy, replace
refchar est_svy.dta
assert "`r(N)'" == "`Nsvy'"
assert "`r(ll)'" == "."
frame drop _bt_ref
svy: regress y x
log using svy_out.txt, text replace name(_bt)
driftcheck estimates using est_svy
_return hold _btr
log close _bt
_return restore _btr
assert r(N_terms_outside) == 0 & r(N_se_outside) == 0
local cn = r(cond_now)
indcond
assert reldif(`cn', r(eig)) < 1e-6
filehas svy_out.txt "log likelihood:"
assert r(n) == 0
* the same weights without the design: same b, other SEs
regress y x [pweight = w]
expect
assert $e_nb == 0
driftcheck estimates using est_svy, nostop
checkr
local md = $e_maxdev
assert `md' > 0
driftcheck estimates using est_svy, seratio(`=`md' * 1.001')
* svy logit
svy: logit yb x
assert e(converged) == 1
driftcheck estimates freeze using est_svyl, replace
svy: logit yb x
driftcheck estimates using est_svyl
assert r(N_terms_outside) == 0
* a subpopulation changes N and the estimates: stop
svy, subpop(if st < 4): logit yb x
capture driftcheck estimates using est_svyl
assert _rc == 9

* ==============================================================================
* Test estimates-13: list() limits the table of differing terms
* Verified: 12 differing terms; default shows 10 rows, list(3) shows 3,
* list(0) shows none; the table is not shown when nothing differs
* ==============================================================================
display as text "{hline 70}"
display as text "TEST estimates-13: list()"
local nm
local b0
local b1
local s1
forvalues i = 1/12 {
    local nm `nm' t`: display %02.0f `i''
    local b0 `b0' 1
    local b1 `b1' 2
    local s1 `s1' 1
}
mkmat2 B0 V0, names(`nm') b(`b0') se(`s1')
fakeest, b(B0) v(V0)
driftcheck estimates freeze using est_list, replace
mkmat2 B1 V1, names(`nm') b(`b1') se(`s1')
fakeest, b(B1) v(V1)
foreach L in default 3 0 {
    local opt = cond("`L'" == "default", "", "list(`L')")
    log using list_`L'.txt, text replace name(_bt)
    driftcheck estimates using est_list, nostop `opt'
    _return hold _btr
    log close _bt
    _return restore _btr
    assert r(N_terms_outside) == 12
    local rows 0
    forvalues i = 1/12 {
        filehas list_`L'.txt "  t`: display %02.0f `i'' "
        local rows = `rows' + r(n)
    }
    local want = cond("`L'" == "default", 10, real("`L'"))
    assert `rows' == `want'
    filehas list_`L'.txt "Terms that differ (first"
    assert r(n) == 1
}
fakeest, b(B0) v(V0)
log using list_none.txt, text replace name(_bt)
driftcheck estimates using est_list
_return hold _btr
log close _bt
_return restore _btr
filehas list_none.txt "Terms that differ"
assert r(n) == 0
capture driftcheck estimates using est_list, list(1.5)
assert _rc == 198

* ==============================================================================
* Test estimates-14: a V much closer to singular warns, does not stop
* Verified: cond 1 -> 1999 (independent eigenvalues 1.999 and 0.001); status
* "warn"; r(cond_now) equals symeigen; the warning text is printed
* ==============================================================================
display as text "{hline 70}"
display as text "TEST estimates-14: condition number warning"
mkmat2 B0 V0, names(a b) b(1 1) se(1 1)
fakeest, b(B0) v(V0)
driftcheck estimates freeze using est_cond, replace
refchar est_cond.dta
assert real("`r(cond)'") == 1
frame drop _bt_ref
matrix V1 = (1, 0.999 \ 0.999, 1)
matrix colnames V1 = a b
matrix rownames V1 = a b
fakeest, b(B0) v(V1)
indcond
assert reldif(r(eig), 1.999 / 0.001) < 1e-9
assert reldif(r(svd), 1.999 / 0.001) < 1e-9
capture erase cond.log
log using cond_out.txt, text replace name(_bt)
driftcheck estimates using est_cond, log(cond.log)
_return hold _btr
log close _bt
_return restore _btr
assert reldif(r(cond_now), 1999) < 1e-9
assert r(N_se_outside) == 0
filehas cond_out.txt "closer to singular"
assert r(n) == 1
ledgerlast cond.log
assert "`r(f9)'" == "warn"
* within ten times: no warning
matrix V1 = (1, 0.8 \ 0.8, 1)
matrix colnames V1 = a b
matrix rownames V1 = a b
fakeest, b(B0) v(V1)
driftcheck estimates using est_cond, log(cond.log)
assert reldif(r(cond_now), 9) < 1e-9
ledgerlast cond.log
assert "`r(f9)'" == "pass"

* ==============================================================================
* Test estimates-15: log() writes one ledger line per check, chained by hash
* Verified: 12 fields; check, reference, n, statistic, status, detail as
* computed here; a stopping check is logged before r(9); verifylog intact
* ==============================================================================
display as text "{hline 70}"
display as text "TEST estimates-15: log()"
capture erase est.log
sysuse auto, clear
regress price mpg weight foreign
matrix B0 = e(b)
matrix V0 = e(V)
driftcheck estimates using est_reg, log(est.log)
ledgerlast est.log
assert r(entries) == 1
assert r(nfields) == 12
assert "`r(f1)'" == "1"
assert "`r(f3)'" == "estimates regress"
assert "`r(f4)'" == "est_reg.dta"
assert "`r(f5)'" == "" & "`r(f6)'" == ""
assert "`r(f7)'" == "74"
assert "`r(f8)'" == "outside=0"
assert "`r(f9)'" == "pass"
assert "`r(f10)'" == "se=0 sign=0 sig=0 unmatched=0"
assert "`r(f11)'" == "start"
local h1 "`r(f12)'"
assert strlen("`h1'") == 64
* a stopping check still writes its line
generate double price2 = price + 0.001*mpg
regress price2 mpg weight foreign
capture driftcheck estimates using est_reg, log(est.log)
assert _rc == 9
ledgerlast est.log
assert r(entries) == 2
assert "`r(f3)'" == "estimates regress"
assert "`r(f8)'" == "outside=1"
assert "`r(f9)'" == "stop"
assert "`r(f11)'" == "`h1'"
regress price mpg weight foreign, vce(robust)
driftcheck estimates using est_reg, nostop log(est.log)
expect
ledgerlast est.log
assert "`r(f9)'" == "stop"
assert "`r(f10)'" == "se=$e_nse sign=0 sig=$e_nsig unmatched=0"
driftcheck verifylog using est.log
assert r(N) == 3
assert r(broken) == 0

* ==============================================================================
* Test estimates-16: allowunsigned, an edited reference, and error paths
* Verified: unsigned reference r(9) unless allowunsigned; an edited reference
* r(9) even with allowunsigned nostop; no e() r(301) for both forms; missing
* file r(601); a reference not made by estimates freeze r(198); bad options
* ==============================================================================
display as text "{hline 70}"
display as text "TEST estimates-16: references and errors"
sysuse auto, clear
regress price mpg weight foreign
* unsigned copy of the reference
frame create _bt_w
frame _bt_w {
    use est_reg, clear
    char _dta[datasignature_si]
    char _dta[datasignature_dt]
    char _dta[datasignature_vl]
    char _dta[datasignature_vl0]
    save est_unsigned, replace
}
frame drop _bt_w
capture driftcheck estimates using est_unsigned
assert _rc == 9
capture driftcheck estimates using est_unsigned, nostop
assert _rc == 9
driftcheck estimates using est_unsigned, allowunsigned
assert r(N_terms_outside) == 0
* an edited reference: one coefficient changed after freezing
frame create _bt_w
frame _bt_w {
    use est_reg, clear
    replace b = b + 1 in 1
    save est_edited, replace
}
frame drop _bt_w
capture driftcheck estimates using est_edited
assert _rc == 9
capture driftcheck estimates using est_edited, allowunsigned nostop
assert _rc == 9
* a reference made by driftcheck freeze (data, not estimates)
frame create _bt_w
frame _bt_w {
    import delimited using "$pkgroot/driftcheck_key.csv", clear varnames(1)
    driftcheck freeze using key_ref, replace
}
frame drop _bt_w
capture driftcheck estimates using key_ref
assert _rc == 198
* a plain dataset: unsigned, so r(9); with allowunsigned it is not an
* estimates reference, so r(198)
frame create _bt_w
frame _bt_w {
    sysuse auto, clear
    save plain_auto, replace
}
frame drop _bt_w
capture driftcheck estimates using plain_auto
assert _rc == 9
capture driftcheck estimates using plain_auto, allowunsigned
assert _rc == 198
* missing file
capture driftcheck estimates using no_such_ref
assert _rc == 601
* bad options and no using
capture driftcheck estimates using est_reg, tolerance(abc)
assert _rc == 198
capture driftcheck estimates using est_reg, seratio(abc)
assert _rc == 198
capture driftcheck estimates using est_reg, bogus
assert _rc == 198
capture driftcheck estimates
assert _rc == 100
* no estimation results in memory
ereturn clear
capture driftcheck estimates using est_reg
assert _rc == 301
capture driftcheck estimates freeze using est_none, replace
assert _rc == 301
capture confirm file est_none.dta
assert _rc == 601
* the reference shown in the output carries the freeze note
regress price mpg weight foreign
driftcheck estimates freeze using est_note, note("checked by hand on 2026-12-20") replace
log using note_out.txt, text replace name(_bt)
driftcheck estimates using est_note
_return hold _btr
log close _bt
_return restore _btr
filehas note_out.txt "note: checked by hand on 2026-12-20"
assert r(n) == 1

* ==============================================================================
* Test estimates-17: terms added and dropped stop; Jaccard counts every term
* Verified: a dropped and an added term each give terms_unmatched against the
* Mata count and r(9); nostop gives rc 0; the Jaccard overlap of nonzero
* terms uses the terms in one result only (3 of 4 shared = 0.75)
* ==============================================================================
display as text "{hline 70}"
display as text "TEST estimates-17: terms added and dropped"
sysuse auto, clear
regress price mpg weight foreign
matrix B0 = e(b)
matrix V0 = e(V)
regress price mpg weight
capture driftcheck estimates using est_reg
assert _rc == 9
driftcheck estimates using est_reg, nostop tolerance(1e9) seratio(1e9)
expect, tolerance(1e9) seratio(1e9)
assert $e_unm == 1
assert r(terms_unmatched) == 1
* added term (poisson with a second regressor)
poisson rep78 mpg weight
capture driftcheck estimates using est_pois, tolerance(1e9) seratio(1e9)
assert _rc == 9
* fake: a b c vs a b d (one dropped, one added)
mkmat2 B0 V0, names(a b c) b(1 2 3) se(1 1 1)
fakeest, b(B0) v(V0)
driftcheck estimates freeze using est_terms, replace
mkmat2 B1 V1, names(a b d) b(1 2 3) se(1 1 1)
fakeest, b(B1) v(V1)
capture driftcheck estimates using est_terms
assert _rc == 9
driftcheck estimates using est_terms, nostop
expect
assert $e_unm == 2
assert r(terms_unmatched) == 2
assert r(N_terms_outside) == 0
* BUG: Jaccard ignores terms in one result only (a,b shared of a,b,c,d = 0.5)
assert reldif($e_jac, 0.5) < 1e-12
assert reldif(r(jaccard), 0.5) < 1e-12
* the real regress with foreign dropped: 3 of 4 nonzero terms shared
sysuse auto, clear
regress price mpg weight foreign
matrix B0 = e(b)
matrix V0 = e(V)
regress price mpg weight
driftcheck estimates using est_reg, nostop
expect
assert reldif($e_jac, 0.75) < 1e-12
* BUG: Jaccard ignores terms in one result only
assert reldif(r(jaccard), 0.75) < 1e-12

* ==============================================================================
* Coverage additions (tests 18 to 25): branches of _driftcheck_estimates and
* _driftcheck_est_freeze that tests 1 to 17 did not reach
* ==============================================================================

* fakeest0: post b and V with no e(N), no ll, and no converged flag
capture program drop fakeest0
program define fakeest0, eclass
    syntax , B(name) V(name) [CMD(string)]
    tempname bb VV
    matrix `bb' = `b'
    matrix `VV' = `v'
    ereturn post `bb' `VV'
    if "`cmd'" == "" local cmd "fakeest0"
    ereturn local cmd "`cmd'"
end

* snap: datasignature, sort order, and e(b) of what is in memory
capture program drop snap
program define snap, rclass
    quietly datasignature
    return local sig "`r(datasignature)'"
    return local sorted "`: sortedby'"
    return local cmd "`e(cmd)'"
    return scalar N = _N
end

* indcondnz: condition number of e(V) after dropping the rows and columns of
* terms with zero variance (base levels, base outcomes, omitted terms), by
* symeigen; those terms carry no information, and their zero eigenvalues come
* back from any eigen solver as round-off of either sign
capture program drop indcondnz
program define indcondnz, rclass
    tempname V L X
    matrix `V' = e(V)
    local keep
    forvalues i = 1/`=rowsof(`V')' {
        if `V'[`i', `i'] > 0 local keep `keep' `i'
    }
    local k : word count `keep'
    tempname S
    matrix `S' = J(`k', `k', 0)
    forvalues i = 1/`k' {
        forvalues j = 1/`k' {
            matrix `S'[`i', `j'] = `V'[`: word `i' of `keep'', `: word `j' of `keep'']
        }
    }
    matrix symeigen `X' `L' = `S'
    return scalar nz = `L'[1, 1] / `L'[1, `k']
    return scalar k = `k'
end

* ==============================================================================
* Test estimates-18: the data and e() in memory survive every exit path, and
* r() is posted even when the comparison stops
* Verified: after a pass, a stop (r(9)), an edited-reference stop, a missing
* file (r(601)), and a non-estimates reference (r(198)), the datasignature, sort
* order, N, e(cmd), and e(b) equal the values before the call; after a stop,
* r() holds the counts that the independent Mata count gives; the help-file
* example runs as printed and its counts match
* ==============================================================================
display as text "{hline 70}"
display as text "TEST estimates-18: memory preserved and r() after a stop"
* help-file example, verbatim
sysuse auto, clear
regress price mpg weight foreign
matrix B0 = e(b)
matrix V0 = e(V)
driftcheck estimates freeze using price_ref, replace
regress price mpg weight foreign, vce(robust)
driftcheck estimates using price_ref, nostop
expect
checkr
* a sorted dataset with an extra variable, so a lost sort or change shows
sysuse auto, clear
generate double extra = runiform()
sort weight make
regress price mpg weight foreign
matrix bkeep = e(b)
snap
local sig0 "`r(sig)'"
local srt0 "`r(sorted)'"
assert "`srt0'" == "weight make"
foreach call in "est_reg" "est_edited, allowunsigned" "no_such_ref" "key_ref" ///
    "plain_auto, allowunsigned" "est_reg, tolerance(0) seratio(0)" {
    capture driftcheck estimates using `call'
    local rc = _rc
    snap
    assert "`r(sig)'" == "`sig0'"
    assert "`r(sorted)'" == "`srt0'"
    assert r(N) == 74
    assert "`r(cmd)'" == "regress"
    assert mreldif(e(b), bkeep) == 0
    display as text "  `call': rc `rc', memory intact"
}
* freeze leaves memory and e() untouched, too
driftcheck estimates freeze using est_keep, replace
snap
assert "`r(sig)'" == "`sig0'" & "`r(sorted)'" == "`srt0'"
assert mreldif(e(b), bkeep) == 0
* r() after a stop: foreign dropped from the model
regress price mpg weight foreign
matrix B0 = e(b)
matrix V0 = e(V)
regress price mpg weight
expect
capture driftcheck estimates using est_reg
assert _rc == 9
assert r(N_terms_outside) == $e_nb
assert r(N_se_outside) == $e_nse
assert r(sign_changes) == $e_nsign
assert r(sig_changes) == $e_nsig
assert r(terms_unmatched) == $e_unm
assert $e_nb == 3 & $e_unm == 1 & $e_nsign == 2
local cn = r(cond_now)
indcond
assert reldif(`cn', r(eig)) < 1e-6
* the stop and nostop messages
log using stopmsg.txt, text replace name(_bt)
capture noisily driftcheck estimates using est_reg
log close _bt
filehas stopmsg.txt "driftcheck stops: the estimates differ from the reference"
assert r(n) == 1
log using nostopmsg.txt, text replace name(_bt)
driftcheck estimates using est_reg, nostop
log close _bt
filehas nostopmsg.txt "not stopping (nostop)"
assert r(n) == 1
filehas nostopmsg.txt "driftcheck stops"
assert r(n) == 0

* ==============================================================================
* Test estimates-19: results without e(N), ll, or converged; a zero V
* Verified: freeze stores "." for N, ll, converged, ic, and cond when e() has
* none or V has no positive eigenvalue; "." against "." is not an N change;
* a reference with a zero V gives no condition warning; a current zero V
* counts every SE as outside (ratio 0), counts no significance change (the
* z-statistic is undefined), returns r(cond_now) missing, and warns;
* ll at freeze but none now is shown as "." and does not stop; a reference
* that converged compared with results that have no flag does not stop
* ==============================================================================
display as text "{hline 70}"
display as text "TEST estimates-19: missing e() entries and a zero V"
matrix B0 = (1, 2)
matrix colnames B0 = a c
matrix V0 = J(2, 2, 0)
matrix colnames V0 = a c
matrix rownames V0 = a c
fakeest0, b(B0) v(V0)
assert missing(e(N))
driftcheck estimates freeze using est_zv, replace
refchar est_zv.dta
foreach c in N ll converged ic cond {
    assert "`r(`c')'" == "."
}
assert "`r(cmd)'" == "fakeest0"
frame drop _bt_ref
* now a regular V: cond_ref is missing, so no condition warning; N . = .
mkmat2 B1 V1, names(a c) b(1 2) se(1 1)
fakeest0, b(B1) v(V1)
capture erase zv.log
log using zv1.txt, text replace name(_bt)
driftcheck estimates using est_zv, log(zv.log)
_return hold _btr
log close _bt
_return restore _btr
* se_ref = 0 never counts as an SE change
assert r(N_se_outside) == 0 & r(N_terms_outside) == 0
assert r(cond_now) == 1
filehas zv1.txt "closer to singular"
assert r(n) == 0
filehas zv1.txt "observations:       reference ., now ."
assert r(n) == 1
ledgerlast zv.log
assert "`r(f9)'" == "pass"
assert "`r(f7)'" == "."
* the reverse: a significant reference, a zero V now
mkmat2 B0 V0, names(a c) b(1 2) se(0.1 0.1)
fakeest0, b(B0) v(V0)
driftcheck estimates freeze using est_nz, replace
matrix Vz = J(2, 2, 0)
matrix colnames Vz = a c
matrix rownames Vz = a c
fakeest0, b(B0) v(Vz)
expect
assert $e_nse == 2 & $e_nsig == 0
capture driftcheck estimates using est_nz
assert _rc == 9
log using zv2.txt, text replace name(_bt)
driftcheck estimates using est_nz, nostop log(zv.log)
_return hold _btr
log close _bt
_return restore _btr
checkr
assert missing(r(cond_now))
filehas zv2.txt "closer to singular"
assert r(n) == 1
ledgerlast zv.log
assert "`r(f9)'" == "stop"
assert "`r(f10)'" == "se=2 sign=0 sig=0 unmatched=0"
assert r(entries) == 2
* ll and converged at freeze, neither now
mkmat2 B0 V0, names(a c) b(1 2) se(0.1 0.1)
fakeest, b(B0) v(V0) ll(-10.5) conv(1) n(50)
driftcheck estimates freeze using est_llc, replace
fakeest, b(B0) v(V0) n(50)
log using zv3.txt, text replace name(_bt)
driftcheck estimates using est_llc
_return hold _btr
log close _bt
_return restore _btr
assert r(N_terms_outside) == 0
filehas zv3.txt "converged:          reference 1, now ."
assert r(n) == 1
filehas zv3.txt "-10.5, now"
assert r(n) == 1

* ==============================================================================
* Test estimates-20: file names with spaces and other suffixes; notes with
* quotes and commas; freeze errors
* Verified: freeze to "my ref.ster" keeps the suffix and writes that file;
* compare reads it; log("my ledger.log") writes a 12-field line naming the
* reference; a note with quotes and a comma round-trips through r(note) and
* the file; freeze with no using r(100), a bad option r(198), a folder that
* does not exist r(603); the failed freezes write no file
* ==============================================================================
display as text "{hline 70}"
display as text "TEST estimates-20: paths, notes, freeze errors"
sysuse auto, clear
regress price mpg weight foreign
matrix B0 = e(b)
matrix V0 = e(V)
driftcheck estimates freeze using "my ref.ster", note(`"model "A", reviewed"') replace
assert `"`r(file)'"' == "my ref.ster"
assert `"`r(note)'"' == `"model "A", reviewed"'
confirm file "my ref.ster"
capture confirm file "my ref.ster.dta"
assert _rc == 601
refchar "my ref.ster"
assert `"`r(note)'"' == `"model "A", reviewed"'
assert r(rows) == 4
frame drop _bt_ref
capture erase "my ledger.log"
regress price mpg weight foreign
driftcheck estimates using "my ref.ster", log("my ledger.log")
assert r(N_terms_outside) == 0
confirm file "my ledger.log"
ledgerlast "my ledger.log"
assert r(nfields) == 12
assert "`r(f4)'" == "my ref.ster"
assert "`r(f9)'" == "pass"
driftcheck verifylog using "my ledger.log"
assert r(broken) == 0
capture driftcheck estimates freeze
assert _rc == 100
capture driftcheck estimates freeze using est_bad, bogus
assert _rc == 198
capture confirm file est_bad.dta
assert _rc == 601
capture driftcheck estimates freeze using "no_such_folder/est_x", replace
assert _rc == 603
* a freeze that fails still leaves e() in memory
assert "`e(cmd)'" == "regress"

* ==============================================================================
* Test estimates-21: multiple equations (mlogit, ologit, hand-made eq names)
* Verified: terms are matched by equation and name: a change in eq2:x alone
* counts 1 term, and eq1:x is untouched; mlogit and ologit (cut points /cut1)
* reruns pass; a new mlogit base outcome renames the o. terms (8 unmatched,
* as the independent count gives); the table shows eq2:x
* ==============================================================================
display as text "{hline 70}"
display as text "TEST estimates-21: multiple equations"
mkmat2 B0 V0, names(eq1:x eq1:_cons eq2:x eq2:_cons) b(1 2 1 2) se(1 1 1 1)
fakeest, b(B0) v(V0)
driftcheck estimates freeze using est_eq, replace
mkmat2 B1 V1, names(eq1:x eq1:_cons eq2:x eq2:_cons) b(1 2 1.5 2) se(1 1 1 1)
fakeest, b(B1) v(V1)
log using eq_out.txt, text replace name(_bt)
driftcheck estimates using est_eq, nostop
_return hold _btr
log close _bt
_return restore _btr
expect
checkr
assert r(N_terms_outside) == 1 & r(terms_unmatched) == 0
filehas eq_out.txt "  eq2:x "
assert r(n) == 1
filehas eq_out.txt "  eq1:x "
assert r(n) == 0
* the same name in another equation is another term
mkmat2 B1 V1, names(eqA:x eq1:_cons eq2:x eq2:_cons) b(1 2 1 2) se(1 1 1 1)
fakeest, b(B1) v(V1)
driftcheck estimates using est_eq, nostop
expect
* BUG: Jaccard ignores terms in one result only (checkr's jaccard line)
checkr
assert r(terms_unmatched) == 2
sysuse auto, clear
mlogit rep78 mpg, baseoutcome(3)
matrix B0 = e(b)
matrix V0 = e(V)
driftcheck estimates freeze using est_mlog, replace
mlogit rep78 mpg, baseoutcome(3)
driftcheck estimates using est_mlog
assert r(N_terms_outside) == 0 & r(terms_unmatched) == 0
local cn = r(cond_now)
* the four base-outcome terms (3:o.mpg, 3o._cons) have zero variance
indcondnz
assert r(k) == 8
* BUG: condition number counts round-off eigenvalues of zero-variance terms
* (driftcheck reports about 2e18; the 8 informative terms give about 8.2e4)
assert reldif(`cn', r(nz)) < 1e-6
mlogit rep78 mpg, baseoutcome(1)
expect
* outcome 1 loses its o. names and outcome 3 gains them: 4 terms each way
assert $e_unm == 8
capture driftcheck estimates using est_mlog
assert _rc == 9
driftcheck estimates using est_mlog, nostop
* BUG: Jaccard ignores terms in one result only (checkr's jaccard line)
checkr
ologit rep78 mpg
matrix B0 = e(b)
matrix V0 = e(V)
driftcheck estimates freeze using est_olog, replace
ologit rep78 mpg
driftcheck estimates using est_olog
assert r(N_terms_outside) == 0 & r(terms_unmatched) == 0
* a cut point moved by hand: one term outside
matrix B1 = e(b)
matrix B1[1, 3] = B1[1, 3] + 0.01
matrix V1 = e(V)
fakeest, b(B1) v(V1) n(69)
expect
assert $e_nb == 1
driftcheck estimates using est_olog, nostop
checkr

* ==============================================================================
* Test estimates-22: the dependent variable, factor bases, omitted terms, and
* long names
* Verified: logit names terms depvar:x, so a renamed outcome leaves every term
* unmatched; regress has no equation names, so the same model on a copy of the
* outcome matches; a new base level (ib2.) changes the names of two terms; a
* collinear o. term (b = 0, se = 0) does not change the Jaccard overlap and
* is not an SE change; two 32-character names that share the first 26
* characters are kept apart
* ==============================================================================
display as text "{hline 70}"
display as text "TEST estimates-22: names"
sysuse auto, clear
generate byte foreign2 = foreign
logit foreign mpg weight
matrix B0 = e(b)
matrix V0 = e(V)
driftcheck estimates freeze using est_dv, replace
logit foreign2 mpg weight
expect
assert $e_unm == 6
driftcheck estimates using est_dv, nostop
* BUG: Jaccard ignores terms in one result only (checkr's jaccard line)
checkr
assert r(terms_unmatched) == 6
generate double price_copy = price
regress price mpg weight foreign
matrix B0 = e(b)
matrix V0 = e(V)
regress price_copy mpg weight foreign
driftcheck estimates using est_reg
assert r(terms_unmatched) == 0 & r(N_terms_outside) == 0
* factor base level
regress price mpg i.rep78
matrix B0 = e(b)
matrix V0 = e(V)
driftcheck estimates freeze using est_fv, replace
driftcheck estimates using est_fv
local cn = r(cond_now)
indcondnz
assert r(k) == 6
assert reldif(`cn', r(nz)) < 1e-6
regress price mpg ib2.rep78
expect, tolerance(1e9) seratio(1e9)
* 1b.rep78 -> 1.rep78 and 2.rep78 -> 2b.rep78
assert $e_unm == 4
driftcheck estimates using est_fv, nostop tolerance(1e9) seratio(1e9)
* BUG: Jaccard ignores terms in one result only (checkr's jaccard line)
checkr
* a collinear duplicate: o.mpg_dup has b = 0 and se = 0
generate double mpg_dup = mpg
regress price mpg weight
matrix B0 = e(b)
matrix V0 = e(V)
driftcheck estimates freeze using est_col0, replace
regress price mpg weight mpg_dup
assert _b[o.mpg_dup] == 0 & _se[o.mpg_dup] == 0
expect
driftcheck estimates using est_col0, nostop
checkr
assert r(terms_unmatched) == 1 & r(N_terms_outside) == 0 & r(N_se_outside) == 0
* long names sharing 26 characters
clear
set obs 200
set seed 77
generate double abcdefghijklmnopqrstuvwxyz_one2 = rnormal()
generate double abcdefghijklmnopqrstuvwxyz_two2 = rnormal()
generate double y = 1 + abcdefghijklmnopqrstuvwxyz_one2 + rnormal()
regress y abcdefghijklmnopqrstuvwxyz_one2 abcdefghijklmnopqrstuvwxyz_two2
matrix B0 = e(b)
matrix V0 = e(V)
driftcheck estimates freeze using est_long, replace
regress y abcdefghijklmnopqrstuvwxyz_two2 abcdefghijklmnopqrstuvwxyz_one2
driftcheck estimates using est_long
assert r(N_terms_outside) == 0 & r(terms_unmatched) == 0
replace y = y + 0.01 * abcdefghijklmnopqrstuvwxyz_two2
regress y abcdefghijklmnopqrstuvwxyz_one2 abcdefghijklmnopqrstuvwxyz_two2
expect
assert $e_nb >= 1
driftcheck estimates using est_long, nostop
checkr

* ==============================================================================
* Test estimates-23: iterations, warn-only status, list() edge, N combined
* Verified: the converged line shows both iteration counts; a run with more
* iterations alone passes; a sign change alone gives rc 0 under the default
* (stop) with status warn and the "match within tolerance" line; list(-1)
* prints no rows; an N change logs status stop with nostop
* ==============================================================================
display as text "{hline 70}"
display as text "TEST estimates-23: iterations, warn-only, list edge"
sysuse auto, clear
logit foreign mpg weight
local ic1 = e(ic)
driftcheck estimates freeze using est_it, replace
logit foreign mpg weight, tolerance(1e-12) ltolerance(1e-14)
local ic2 = e(ic)
log using it_out.txt, text replace name(_bt)
driftcheck estimates using est_it, tolerance(1e-4)
_return hold _btr
log close _bt
_return restore _btr
assert r(N_terms_outside) == 0
filehas it_out.txt "iterations: `ic1' and `ic2'"
assert r(n) == 1
* warn-only: a sign change of a tiny coefficient inside the tolerance
mkmat2 B0 V0, names(a b) b(1 1e-8) se(1 1)
fakeest, b(B0) v(V0)
driftcheck estimates freeze using est_w, replace
mkmat2 B1 V1, names(a b) b(1 -1e-8) se(1 1)
fakeest, b(B1) v(V1)
capture erase w.log
log using w_out.txt, text replace name(_bt)
driftcheck estimates using est_w, log(w.log)
_return hold _btr
log close _bt
_return restore _btr
expect
checkr
assert r(sign_changes) == 1 & r(N_terms_outside) == 0
filehas w_out.txt "The estimates match the reference within tolerance."
assert r(n) == 1
ledgerlast w.log
assert "`r(f9)'" == "warn"
* list(-1): the header prints, no rows
mkmat2 B1 V1, names(a b) b(2 1e-8) se(1 1)
fakeest, b(B1) v(V1)
log using lneg.txt, text replace name(_bt)
driftcheck estimates using est_w, nostop list(-1)
_return hold _btr
log close _bt
_return restore _btr
assert r(N_terms_outside) == 1
filehas lneg.txt "Terms that differ (first -1)"
assert r(n) == 1
filehas lneg.txt "  a          "
assert r(n) == 0
* N changed with nostop is logged as stop
fakeest, b(B0) v(V0) n(101)
driftcheck estimates using est_w, nostop log(w.log)
ledgerlast w.log
assert "`r(f9)'" == "stop"
assert "`r(f7)'" == "101"
assert "`r(f8)'" == "outside=0"
display as result "BATTERY estimates PASSED"
