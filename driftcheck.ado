*! version 0.1.1  2026-12-09  Eric A. Booth, Sr Researcher, Texas 2036
*! driftcheck: freeze answers and results once, then stop any run that drifts from them
* version 16.0 suffices: datasignature, merge, kap, and long-standing syntax.

program define driftcheck
    version 16.0
    gettoken sub rest : 0, parse(" ,")
    if `"`sub'"' == "freeze" {
        _driftcheck_freeze `macval(rest)'
    }
    else if `"`sub'"' == "labels" {
        _driftcheck_labels `macval(rest)'
    }
    else if `"`sub'"' == "values" {
        _driftcheck_values `macval(rest)'
    }
    else if `"`sub'"' == "describe" {
        _driftcheck_describe `macval(rest)'
    }
    else {
        display as error "type {bf:driftcheck freeze}, {bf:labels}, {bf:values}, or {bf:describe}; see {help driftcheck}"
        exit 198
    }
end

* ---------------------------------------------------------------------------
* driftcheck freeze: save the data in memory as the reference, signed
* ---------------------------------------------------------------------------
program define _driftcheck_freeze, rclass
    version 16.0
    syntax using/ [, NOTE(string) REPLACE]
    if c(N) == 0 {
        display as error "no observations in memory to freeze"
        exit 2000
    }
    mata: st_local("sfx", pathsuffix(st_local("using")))
    if "`sfx'" == "" local using `"`using'.dta"'
    if "`replace'" == "" {
        capture confirm new file `"`using'"'
        if _rc {
            display as error `"file `using' already exists; a frozen reference is replaced only with the replace option"'
            exit 602
        }
    }
    local when = string(clock("`c(current_date)' `c(current_time)'", "DMYhms"), "%tcCCYY-NN-DD_HH:MM")
    local when = subinstr("`when'", "_", " ", 1)
    local ver "Stata `c(stata_version)'"
    preserve
    char _dta[driftcheck_frozen] "`when'"
    char _dta[driftcheck_stata] "`ver'"
    char _dta[driftcheck_note] `"`note'"'
    quietly datasignature set, reset
    local sig `"`r(datasignature)'"'
    quietly save `"`using'"', `replace'
    restore
    display as text `"Frozen: {res}`=_N'{txt} rows saved to {res}`using'{txt} (`when', `ver')"'
    if `"`note'"' != "" display as text `"Note: `note'"'
    return local file `"`using'"'
    return local frozen "`when'"
    return local note `"`note'"'
    return local datasignature `"`sig'"'
end

* ---------------------------------------------------------------------------
* driftcheck describe: what a reference holds, and whether it changed
* ---------------------------------------------------------------------------
program define _driftcheck_describe, rclass
    version 16.0
    syntax using/
    preserve
    _driftcheck_load `"`using'"' "full"
    local changed `r(changed)'
    local signed `r(signed)'
    local frozen `"`r(frozen)'"'
    local note `"`r(note)'"'
    display as text "  rows:      " as result _N
    display as text "  variables: " as result "`c(k)'"
    return scalar N = _N
    return scalar changed = `changed'
    return scalar signed = `signed'
    return local frozen `"`frozen'"'
    return local note `"`note'"'
    restore
end

* load a reference, report its provenance, and check its signature
program define _driftcheck_load, rclass
    args file how
    mata: st_local("sfx", pathsuffix(st_local("file")))
    if "`sfx'" == "" local file `"`file'.dta"'
    capture confirm file `"`file'"'
    if _rc {
        display as error `"reference file not found: `file'"'
        exit 601
    }
    quietly use `"`file'"', clear
    local frozen : char _dta[driftcheck_frozen]
    local ver    : char _dta[driftcheck_stata]
    local note   : char _dta[driftcheck_note]
    local sigchar : char _dta[datasignature_si]
    local changed 0
    local signed = `"`sigchar'"' != ""
    if `signed' {
        capture datasignature confirm
        if _rc local changed 1
    }
    mata: st_local("base", pathbasename(st_local("file")))
    if "`how'" == "full" {
        * describe: where the reference came from
        if "`frozen'" != "" {
            display as text `"Reference: {res}`base'{txt}, frozen `frozen' (`ver')"'
        }
        else display as text `"Reference: {res}`base'{txt} (not made by driftcheck freeze)"'
        if `"`note'"' != "" display as text `"  note:      `note'"'
        if `changed' {
            display as error "  the reference has changed since it was frozen"
        }
        else if `signed' display as text "  signature: unchanged since it was frozen"
        else display as text "  signature: none, so edits to the file cannot be detected"
    }
    else if "`how'" == "brief" {
        * comparisons: the same lines on every run, so logs can be compared
        if `changed' {
            display as error `"Reference: `base' has changed since it was frozen"'
        }
        else if `signed' display as text `"Reference: {res}`base'{txt}, unchanged since it was frozen"'
        else display as text `"Reference: {res}`base'{txt}, not signed, so edits cannot be detected"'
        if `"`note'"' != "" display as text `"  note: `note'"'
    }
    return scalar changed = `changed'
    return scalar signed = `signed'
    return local frozen `"`frozen'"'
    return local note `"`note'"'
end

* the id of row i as text, using value labels when the id has them
program define _driftcheck_idtext, rclass
    args i id
    local idtxt ""
    foreach v of local id {
        capture confirm string variable `v'
        if !_rc local t = `v'[`i']
        else {
            local lab : value label `v'
            if "`lab'" != "" local t : label `lab' `=`v'[`i']'
            else local t = strofreal(`v'[`i'], "%18.0g")
        }
        local idtxt `"`idtxt' `t'"'
    }
    return local text = strtrim(`"`idtxt'"')
end

* the reference, merged with the data in memory on id()
program define _driftcheck_merge, rclass
    args file id var ref
    tempfile cur
    quietly save `"`cur'"'
    _driftcheck_load `"`file'"' "brief"
    local changed = r(changed)
    capture confirm variable `var', exact
    if _rc {
        display as error "the reference has no variable named `var'"
        exit 111
    }
    foreach v of local id {
        capture confirm variable `v', exact
        if _rc {
            display as error "the reference has no id variable named `v'"
            exit 111
        }
    }
    capture isid `id'
    if _rc {
        display as error "id() does not identify the rows of the reference uniquely"
        exit 459
    }
    keep `id' `var'
    rename `var' `ref'
    tempfile reff
    quietly save `"`reff'"'
    quietly use `"`cur'"', clear
    keep `id' `var'
    quietly merge 1:1 `id' using `"`reff'"'
    return scalar changed = `changed'
end

* ---------------------------------------------------------------------------
* driftcheck labels: categorical answers against frozen answers
* ---------------------------------------------------------------------------
program define _driftcheck_labels, rclass
    version 16.0
    syntax varname using/ , ID(varlist) [MINagree(real 1) LIST(integer 10) noSTOP SAVing(string asis)]
    if `minagree' < 0 | `minagree' > 1 {
        display as error "minagree() must be between 0 and 1"
        exit 198
    }
    if `list' < 0 {
        display as error "list() must be 0 or more"
        exit 198
    }
    local var `varlist'
    capture isid `id'
    if _rc {
        display as error "id() does not identify the rows in memory uniquely"
        exit 459
    }
    local isstr = substr("`: type `var''", 1, 3) == "str"

    preserve
    tempvar ref
    _driftcheck_merge `"`using'"' "`id'" `var' `ref'
    local changed = r(changed)
    if `changed' {
        restore
        display as error "driftcheck stops: the frozen reference was edited after it was frozen"
        exit 9
    }
    local rstr = substr("`: type `ref''", 1, 3) == "str"
    if `isstr' != `rstr' {
        display as error "`var' is a string in one file and numeric in the other"
        exit 109
    }
    * missing answers: empty strings or missing numbers
    tempvar mnew mref status
    if `isstr' {
        quietly generate byte `mnew' = trim(`var') == "" | _merge == 2
        quietly generate byte `mref' = trim(`ref') == "" | _merge == 1
    }
    else {
        quietly generate byte `mnew' = missing(`var') | _merge == 2
        quietly generate byte `mref' = missing(`ref') | _merge == 1
    }
    quietly generate str9 `status' = ""
    quietly replace `status' = "new row" if _merge == 1
    quietly replace `status' = "missing" if _merge != 1 & `mnew'
    quietly replace `status' = "same"    if _merge == 3 & !`mnew' & `var' == `ref'
    quietly replace `status' = "changed" if _merge == 3 & !`mnew' & `status' == ""
    quietly replace `status' = "same"    if _merge == 3 & `mnew' & `mref'

    quietly count if _merge != 1
    local N = r(N)
    if `N' == 0 {
        restore
        display as error "no rows of the reference match the rows in memory on id()"
        exit 2000
    }
    quietly count if `status' == "same" & _merge != 1
    local nsame = r(N)
    quietly count if `status' == "changed"
    local nchanged = r(N)
    quietly count if `status' == "missing"
    local nmissing = r(N)
    quietly count if `status' == "new row"
    local nnew = r(N)
    local agree = `nsame' / `N'

    * kappa over the rows answered both times, with one coding for both
    tempvar cnew cref
    if `isstr' {
        tempname lbl
        quietly encode `ref' if _merge == 3 & !`mnew' & !`mref', generate(`cref') label(`lbl')
        quietly encode `var' if _merge == 3 & !`mnew' & !`mref', generate(`cnew') label(`lbl')
    }
    else {
        quietly generate double `cref' = `ref' if _merge == 3 & !`mnew' & !`mref'
        quietly generate double `cnew' = `var' if _merge == 3 & !`mnew' & !`mref'
    }
    local kappa = .
    quietly count if !missing(`cref', `cnew')
    if r(N) > 1 {
        capture quietly kap `cref' `cnew'
        if !_rc local kappa = r(kappa)
    }

    display as text "Answers compared: " as result `N' as text " rows on " as result "`id'"
    display as text "  same:    " as result %6.0f `nsame' as text "  (" ///
        as result strtrim(string(100*`agree', "%5.1f")) as text "%)"
    display as text "  changed: " as result %6.0f `nchanged'
    display as text "  missing: " as result %6.0f `nmissing' as text "  (answered before, not now)"
    if `nnew' display as text "  new:     " as result %6.0f `nnew' as text "  (rows not in the reference; not compared)"
    if `kappa' < . display as text "  kappa:   " as result %6.3f `kappa'

    if `nchanged' {
        display as text _n "Changed answers (reference -> now):"
        tempvar pair
        if `isstr' quietly generate `pair' = `ref' + " -> " + `var' if `status' == "changed"
        else       quietly generate `pair' = string(`ref') + " -> " + string(`var') if `status' == "changed"
        quietly levelsof `pair' if `status' == "changed", local(pairs)
        foreach p of local pairs {
            quietly count if `pair' == `"`p'"'
            display as text "  " as result %5.0f r(N) as text `"  `p'"'
        }
        if `list' > 0 {
            display as text _n "First changed rows:"
            quietly sort `id'
            local shown 0
            forvalues i = 1/`=_N' {
                if `shown' < `list' & `status'[`i'] == "changed" {
                    _driftcheck_idtext `i' "`id'"
                    display as text `"  `id' `r(text)':  "' as result `"`=`pair'[`i']'"'
                    local ++shown
                }
            }
        }
    }

    if `"`saving'"' != "" {
        keep `id' `ref' `var' `status'
        rename `ref' `var'_ref
        rename `status' status
        label variable `var'_ref "answer in the frozen reference"
        label variable `var' "answer now"
        label variable status "same, changed, missing (now), or new row"
        quietly save `saving'
    }
    restore

    return scalar N = `N'
    return scalar same = `nsame'
    return scalar changed = `nchanged'
    return scalar missing = `nmissing'
    return scalar new = `nnew'
    return scalar agree = `agree'
    return scalar kappa = `kappa'
    return scalar minagree = `minagree'

    local mtxt = strofreal(`minagree', "%12.0g")
    if substr("`mtxt'", 1, 1) == "." local mtxt "0`mtxt'"
    if `agree' < `minagree' {
        display as text ""
        if "`stop'" == "" {
            display as error "driftcheck stops: agreement " %5.3f `agree' " is below minagree(`mtxt')"
            exit 9
        }
        display as text "agreement " as result %5.3f `agree' as text " is below minagree(`mtxt'); not stopping (nostop)"
    }
    else display as text _n "Agreement " as result %5.3f `agree' as text " meets minagree(`mtxt')."
end

* ---------------------------------------------------------------------------
* driftcheck values: numbers against frozen numbers, within a tolerance
* ---------------------------------------------------------------------------
program define _driftcheck_values, rclass
    version 16.0
    syntax varname(numeric) using/ , ID(varlist) [TOLerance(real 1e-6) LIST(integer 10) noSTOP SAVing(string asis)]
    if `tolerance' < 0 {
        display as error "tolerance() must be 0 or more"
        exit 198
    }
    if `list' < 0 {
        display as error "list() must be 0 or more"
        exit 198
    }
    local var `varlist'
    capture isid `id'
    if _rc {
        display as error "id() does not identify the rows in memory uniquely"
        exit 459
    }
    preserve
    tempvar ref
    _driftcheck_merge `"`using'"' "`id'" `var' `ref'
    local changed = r(changed)
    if `changed' {
        restore
        display as error "driftcheck stops: the frozen reference was edited after it was frozen"
        exit 9
    }
    capture confirm numeric variable `ref'
    if _rc {
        display as error "`var' is a string in the reference"
        exit 109
    }
    tempvar diff status
    quietly generate double `diff' = `var' - `ref' if _merge == 3
    quietly generate str9 `status' = ""
    quietly replace `status' = "new row" if _merge == 1
    quietly replace `status' = "missing" if _merge == 2
    quietly replace `status' = "same" if _merge == 3 & missing(`var') & missing(`ref')
    quietly replace `status' = "missing" if _merge == 3 & missing(`var') & !missing(`ref')
    quietly replace `status' = "within" if _merge == 3 & !missing(`var', `ref') & ///
        abs(`diff') <= `tolerance' * max(1, abs(`ref'))
    quietly replace `status' = "outside" if _merge == 3 & `status' == ""
    quietly count if _merge != 1
    local N = r(N)
    if `N' == 0 {
        restore
        display as error "no rows of the reference match the rows in memory on id()"
        exit 2000
    }
    quietly count if inlist(`status', "same", "within")
    local nok = r(N)
    quietly count if `status' == "outside"
    local nout = r(N)
    quietly count if `status' == "missing"
    local nmissing = r(N)
    quietly count if `status' == "new row"
    local nnew = r(N)
    tempvar ad
    quietly generate double `ad' = abs(`diff')
    quietly summarize `ad' if _merge == 3, meanonly
    local maxdiff = cond(r(N) > 0, r(max), .)
    local nfail = `nout' + `nmissing'

    display as text "Values compared: " as result `N' as text " rows on " as result "`id'" ///
        as text ", tolerance " as result %9.0g `tolerance' as text " x max(1, |reference|)"
    display as text "  within tolerance:  " as result %6.0f `nok'
    display as text "  outside tolerance: " as result %6.0f `nout'
    display as text "  missing now:       " as result %6.0f `nmissing'
    if `nnew' display as text "  new rows:          " as result %6.0f `nnew' as text "  (not in the reference; not compared)"
    if `maxdiff' < . display as text "  largest difference: " as result %10.0g `maxdiff'

    if `nfail' & `list' > 0 {
        display as text _n "Rows that differ (first `list'):"
        display as text "  " %-22s abbrev("`id'", 22) %12s "reference" %12s "now" %12s "difference"
        quietly sort `id'
        local shown 0
        forvalues i = 1/`=_N' {
            if `shown' < `list' & inlist(`status'[`i'], "outside", "missing") {
                _driftcheck_idtext `i' "`id'"
                display as text "  " %-22s abbrev(`"`r(text)'"', 22) as result ///
                    %12.0g `ref'[`i'] %12.0g `var'[`i'] %12.0g `diff'[`i']
                local ++shown
            }
        }
    }

    if `"`saving'"' != "" {
        keep `id' `ref' `var' `diff' `status'
        rename `ref' `var'_ref
        rename `diff' difference
        rename `status' status
        label variable `var'_ref "value in the frozen reference"
        label variable `var' "value now"
        label variable difference "now minus reference"
        label variable status "within, outside, same (both missing), missing (now), or new row"
        quietly save `saving'
    }
    restore

    return scalar N = `N'
    return scalar within = `nok'
    return scalar outside = `nout'
    return scalar missing = `nmissing'
    return scalar new = `nnew'
    return scalar maxdiff = `maxdiff'
    return scalar tolerance = `tolerance'

    if `nfail' {
        display as text ""
        if "`stop'" == "" {
            display as error "driftcheck stops: `nfail' of `N' values drifted from the reference"
            exit 9
        }
        display as text "`nfail' of `N' values drifted; not stopping (nostop)"
    }
    else display as text _n "All `N' values match the reference within tolerance."
end
