*! version 0.2.5  2026-12-27  Eric A. Booth, Sr Researcher, Texas 2036
*! driftcheck: freeze answers and results once, then stop any run that drifts from them
* version 16.0 suffices for the Stata commands used; Python must be set up
* (see -help python-), because hashes are SHA-256 computed by Python.

program define driftcheck
    version 16.0
    capture quietly python query
    if _rc {
        display as error "driftcheck needs Stata with Python set up (see {help python}); it uses"
        display as error "Python to compute SHA-256 hashes of references, prompts, files, and logs"
        exit 198
    }
    gettoken sub rest : 0, parse(" ,")
    if `"`sub'"' == "" | `"`sub'"' == "scorecard" {
        _driftcheck_scorecard `macval(rest)'
    }
    else if `"`sub'"' == "freeze" {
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
    else if `"`sub'"' == "estimates" {
        _driftcheck_estimates `macval(rest)'
    }
    else if `"`sub'"' == "weights" {
        _driftcheck_weights `macval(rest)'
    }
    else if `"`sub'"' == "code" {
        _driftcheck_code `macval(rest)'
    }
    else if `"`sub'"' == "file" {
        _driftcheck_file `macval(rest)'
    }
    else if `"`sub'"' == "invariance" {
        _driftcheck_invariance `macval(rest)'
    }
    else if `"`sub'"' == "power" {
        _driftcheck_power `macval(rest)'
    }
    else if `"`sub'"' == "verifylog" {
        _driftcheck_verifylog `macval(rest)'
    }
    else {
        capture confirm variable `sub', exact
        if !_rc {
            _driftcheck_scorecard `macval(0)'
            exit
        }
        display as error "unknown subcommand; use scorecard, freeze, labels, values, estimates,"
        display as error "weights, code, file, invariance, power, verifylog, or describe;"
        display as error "see {help driftcheck}"
        exit 198
    }
end

* ===========================================================================
* shared helpers
* ===========================================================================

* SHA-256 of a text string or a file, computed by Python
program define _driftcheck_hash, rclass
    args mode what
    local h ""
    if "`mode'" == "text" {
        python: from sfi import Macro; import hashlib; Macro.setLocal("h", hashlib.sha256(Macro.getLocal("what").encode("utf-8")).hexdigest())
    }
    else {
        python: from sfi import Macro; import hashlib, os; f = open(os.path.expanduser(Macro.getLocal("what")), "rb"); Macro.setLocal("h", hashlib.sha256(f.read()).hexdigest()); f.close()
    }
    return local hash "`h'"
    return local method "sha256"
end

* the text a prompt() option names: a file's hash if the file exists,
* otherwise the hash of the text itself
program define _driftcheck_prompthash, rclass
    args p
    if `"`p'"' == "" {
        return local hash ""
        exit
    }
    capture confirm file `"`p'"'
    if !_rc _driftcheck_hash file `"`p'"'
    else    _driftcheck_hash text `"`p'"'
    return local hash `"`r(hash)'"'
end

* stop when Stata reads a part of a file name as a macro: opt is the option
program define _driftcheck_badname
    args opt
    if "`opt'" == "" exit
    display as error "`opt': Stata reads a part of the name as a macro ($ or a left quote); use another name"
    exit 198
end

* before any work: log() must name a new file or a driftcheck log, and a file
* the command writes cannot be a file it reads or the other file it writes
program define _driftcheck_outputs
    args log out input prompt
    if `"`log'"' != "" {
        capture confirm file `"`log'"'
        if !_rc {
            tempname fh
            file open `fh' using `"`log'"', read binary
            file read `fh' %17s start
            file close `fh'
            if `"`macval(start)'"' != "# driftcheck log," {
                display as error `"log(): `log' exists and is not a driftcheck log; choose another name"'
                exit 602
            }
        }
    }
    if `"`out'"' == "" exit
    gettoken out opts : out, parse(",")
    local out `out'
    mata: st_local("same", strofreal(_driftcheck_samefile(st_local("out"), st_local("input"))))
    if `same' {
        display as error `"`out' is the file that driftcheck reads; choose another name for the results"'
        exit 602
    }
    if `"`prompt'"' != "" {
        capture confirm file `"`prompt'"'
        if !_rc {
            mata: st_local("same", strofreal(_driftcheck_samefile(st_local("out"), st_local("prompt"))))
            if `same' {
                display as error `"`out' is the prompt() file; choose another name for the results"'
                exit 602
            }
        }
    }
    if `"`log'"' != "" {
        mata: st_local("same", strofreal(pathsuffix(st_local("log")) != "" & _driftcheck_samefile(st_local("out"), st_local("log"))))
        if `same' {
            display as error `"log() and the results name the same file, `out'; choose another name"'
            exit 602
        }
    }
end

* freeze() and compare() or check() cannot name one existing reference: it
* would be replaced before the comparison
program define _driftcheck_tworefs
    args new old opt
    if `"`new'"' == "" | `"`old'"' == "" exit
    local f `"`old'"'
    mata: st_local("sfx", pathsuffix(st_local("f")))
    if "`sfx'" == "" local f `"`f'.dta"'
    capture confirm file `"`f'"'
    if _rc exit
    mata: st_local("same", strofreal(_driftcheck_samefile(st_local("new"), st_local("old"))))
    if `same' {
        display as error `"freeze() and `opt'() name the same reference, `old';"'
        display as error "compare first, and freeze in a second call"
        exit 602
    }
end

* append one line to a hash-chained log; each line stores the hash of the
* line before it, so editing or deleting an earlier line breaks the chain
program define _driftcheck_ledger
    args logfile sub reference model fingerprint n stat status detail
    local now = string(clock("`c(current_date)' `c(current_time)'", "DMYhms"), "%tcCCYY-NN-DD_HH:MM:SS")
    local now = subinstr("`now'", "_", " ", 1)
    local prev "start"
    local seq 0
    capture confirm file `"`logfile'"'
    if !_rc {
        tempname fh
        file open `fh' using `"`logfile'"', read text
        file read `fh' line
        while r(eof) == 0 {
            if substr(`"`macval(line)'"', 1, 1) != "#" & `"`macval(line)'"' != "" {
                local last `"`macval(line)'"'
                local ++seq
            }
            file read `fh' line
        }
        file close `fh'
        if `seq' > 0 {
            mata: _driftcheck_splitlast(st_local("last"))
            local prev `"`hashfield'"'
        }
    }
    local ++seq
    local t = char(9)
    local body `"`seq'`t'`now'`t'`sub'`t'`reference'`t'`model'`t'`fingerprint'`t'`n'`t'`stat'`t'`status'`t'`detail'`t'`prev'"'
    _driftcheck_hash text `"`macval(body)'"'
    local h `"`r(hash)'"'
    local method `"`r(method)'"'
    tempname fw
    capture confirm file `"`logfile'"'
    if _rc {
        file open `fw' using `"`logfile'"', write text
        file write `fw' "# driftcheck log, one line per check; the last field is the SHA-256 of the line, which includes the hash of the line before it" _n
        file write `fw' "# seq`t'time`t'check`t'reference`t'llm`t'fingerprint`t'n`t'statistic`t'status`t'detail`t'previous`t'hash" _n
    }
    else file open `fw' using `"`logfile'"', write text append
    file write `fw' `"`macval(body)'`t'`h'"' _n
    file close `fw'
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
    foreach c in llm fingerprint temperature seed prompt band_var band_p band_min band_max band_R {
        local `c' : char _dta[driftcheck_`c']
        return local `c' `"``c''"'
    }
    mata: st_local("base", pathbasename(st_local("file")))
    if "`how'" == "full" {
        if "`frozen'" != "" {
            display as text `"Reference: {res}`base'{txt}, frozen `frozen' (`ver')"'
        }
        else display as text `"Reference: {res}`base'{txt} (not made by driftcheck freeze)"'
        if `"`note'"' != "" display as text `"  note:      `note'"'
        foreach c in llm fingerprint temperature seed prompt {
            if `"``c''"' != "" display as text "  " %-11s "`c':" `"``c''"'
        }
        if "`band_p'" != "" {
            display as text "  replicate runs: " as result "`band_R'" as text ///
                " of `band_var', mean agreement " as result %5.3f `band_p' ///
                as text " (lowest " as result %5.3f `band_min' as text ", highest " ///
                as result %5.3f `band_max' as text ")"
        }
        if `changed' {
            display as error "  the reference has changed since it was frozen"
        }
        else if `signed' display as text "  signature: unchanged since it was frozen"
        else display as text "  signature: none, so edits to the file cannot be detected"
    }
    else if "`how'" == "brief" {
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
    return local base `"`base'"'
end

* stop, unless the user asked to continue; unsigned references are refused
* unless allowunsigned is given
program define _driftcheck_refcheck
    args changed signed allowunsigned
    if `changed' {
        display as error "driftcheck stops: the frozen reference was edited after it was frozen"
        exit 9
    }
    if !`signed' & "`allowunsigned'" == "" {
        display as error "driftcheck stops: the reference has no data signature, so edits to it"
        display as error "cannot be detected;"
        display as error "freeze it again with driftcheck freeze, or add the allowunsigned option"
        exit 9
    }
end

* compare the instrument settings given now with those stored at freeze
program define _driftcheck_meta, rclass
    syntax [, LLM(string) FINGERprint(string) TEMPerature(string) SEED(string) PROMPT(string) ///
        R_llm(string) R_fingerprint(string) R_temperature(string) R_seed(string) R_prompt(string)]
    local nwarn 0
    if `"`prompt'"' != "" {
        _driftcheck_prompthash `"`prompt'"'
        local prompt `"`r(hash)'"'
    }
    foreach c in llm fingerprint temperature seed prompt {
        if `"``c''"' != "" & `"`r_`c''"' != "" & `"``c''"' != `"`r_`c''"' {
            local what = cond("`c'" == "prompt", "prompt hash", "`c'")
            display as text "  warning: " as result "`what'" as text " was " as result `"`r_`c''"' ///
                as text " at freeze and is " as result `"``c''"' as text " now"
            local ++nwarn
        }
    }
    return scalar nwarn = `nwarn'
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
        local idtxt `"`macval(idtxt)' `macval(t)'"'
    }
    return local text = strtrim(`"`macval(idtxt)'"')
end

* the reference, merged with the data in memory on id(); variables named in
* extra are brought from the reference as _dcr1, _dcr2, ... in the order
* listed (numbered, not prefixed, so names of any length work)
program define _driftcheck_merge, rclass
    args file id var ref extra
    tempfile cur
    quietly save `"`cur'"'
    _driftcheck_load `"`file'"' "brief"
    foreach r in changed signed {
        local `r' = r(`r')
    }
    foreach c in llm fingerprint temperature seed prompt band_var band_p band_min band_max band_R base {
        local `c' `"`r(`c')'"'
    }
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
    foreach v of local extra {
        capture confirm variable `v', exact
        if _rc {
            display as error "the reference has no variable named `v'"
            exit 111
        }
    }
    capture isid `id'
    if _rc {
        display as error "id() does not identify the rows of the reference uniquely"
        exit 459
    }
    * copies, not renamed variables, so an option may name the answer or an id
    local j 0
    local copies
    foreach v of local extra {
        quietly clonevar _dcr`++j' = `v'
        local copies `copies' _dcr`j'
    }
    keep `id' `var' `copies'
    rename `var' `ref'
    tempfile reff
    quietly save `"`reff'"'
    quietly use `"`cur'"', clear
    local keepnow `id' `var'
    foreach v of local extra {
        capture confirm variable `v', exact
        if !_rc local keepnow `keepnow' `v'
    }
    keep `: list uniq keepnow'
    quietly merge 1:1 `id' using `"`reff'"'
    return scalar changed = `changed'
    return scalar signed = `signed'
    foreach c in llm fingerprint temperature seed prompt band_var band_p band_min band_max band_R base {
        return local `c' `"``c''"'
    }
end

* a proportion with Wilson and exact intervals, and the one-sided exact upper
* bound on the share that differs
program define _driftcheck_ci, rclass
    args N k level
    quietly cii proportions `N' `k', wilson level(`level')
    return scalar wlb = r(lb)
    return scalar wub = r(ub)
    quietly cii proportions `N' `k', exact level(`level')
    return scalar elb = r(lb)
    return scalar eub = r(ub)
    * one-sided exact (Clopper-Pearson) bound computed directly, so any
    * level() that cilevel accepts works (no doubled level passed to cii)
    if `k' == 0 return scalar diffub = 1
    else return scalar diffub = invbinomial(`N', `N' - `k', (100 - `level') / 100)
end

* ===========================================================================
* driftcheck freeze: save the data in memory as the reference, signed
* ===========================================================================
program define _driftcheck_freeze, rclass
    version 16.0
    syntax using/ [, NOTE(string) REPLACE LLM(string) FINGERprint(string) ///
        TEMPerature(string) SEED(string) PROMPT(string) ///
        ANSwer(varname) REPlicates(varlist)]
    mata: _driftcheck_names("using")
    _driftcheck_badname `badname'
    if c(N) == 0 {
        display as error "no observations in memory to freeze"
        exit 2000
    }
    if ("`replicates'" != "") != ("`answer'" != "") {
        display as error "replicates() and answer() go together: answer() names the frozen answers,"
        display as error "replicates() the answers from other runs of the same LLM version"
        exit 198
    }
    mata: st_local("sfx", pathsuffix(st_local("using")))
    if "`sfx'" == "" local using `"`using'.dta"'
    capture confirm new file `"`using'"'
    local rc = _rc
    if `rc' == 602 & "`replace'" == "" {
        display as error `"file `using' already exists;"'
        display as error "a frozen reference is replaced only with the replace option"
        exit 602
    }
    if `rc' & `rc' != 602 {
        display as error `"cannot write `using'; check the folder and the file name"'
        exit `rc'
    }
    if `"`prompt'"' != "" & `rc' == 602 _driftcheck_outputs "" `"`"`using'"'"' "" `"`prompt'"'
    local when = string(clock("`c(current_date)' `c(current_time)'", "DMYhms"), "%tcCCYY-NN-DD_HH:MM")
    local when = subinstr("`when'", "_", " ", 1)
    local ver "Stata `c(stata_version)'"
    if `"`prompt'"' != "" {
        _driftcheck_prompthash `"`prompt'"'
        local prompt `"`r(hash)'"'
    }

    * replicate runs: agreement of each run with the frozen answers
    if "`replicates'" != "" {
        local isstr = substr("`: type `answer''", 1, 3) == "str"
        local R 0
        local sum 0
        local min 1
        local max 0
        local nrow 0
        foreach r of local replicates {
            if (substr("`: type `r''", 1, 3) == "str") != `isstr' {
                display as error "`r' and `answer' must both be strings or both be numeric"
                exit 109
            }
            if `isstr' quietly count if trim(`answer') != ""
            else       quietly count if !missing(`answer')
            local nrow = r(N)
            if `nrow' == 0 {
                display as error "`answer' has no answers, so the replicate runs cannot be compared"
                exit 2000
            }
            if `isstr' quietly count if trim(`answer') != "" & `r' == `answer'
            else       quietly count if !missing(`answer') & `r' == `answer'
            local a = r(N) / `nrow'
            local sum = `sum' + `a'
            local min = min(`min', `a')
            local max = max(`max', `a')
            local ++R
        }
        local bp = `sum' / `R'
    }

    preserve
    char _dta[driftcheck_frozen] "`when'"
    char _dta[driftcheck_stata] "`ver'"
    char _dta[driftcheck_note] `"`note'"'
    foreach c in llm fingerprint temperature seed prompt {
        char _dta[driftcheck_`c'] `"``c''"'
    }
    if "`replicates'" != "" {
        char _dta[driftcheck_band_var] "`answer'"
        char _dta[driftcheck_band_p] "`=strofreal(`bp', "%18.0g")'"
        char _dta[driftcheck_band_min] "`=strofreal(`min', "%18.0g")'"
        char _dta[driftcheck_band_max] "`=strofreal(`max', "%18.0g")'"
        char _dta[driftcheck_band_R] "`R'"
    }
    else {
        foreach x in band_var band_p band_min band_max band_R {
            char _dta[driftcheck_`x']
        }
    }
    quietly datasignature set, reset
    local sig `"`r(datasignature)'"'
    quietly save `"`using'"', `replace'
    restore
    display as text `"Frozen: {res}`=_N'{txt} rows saved to {res}`using'{txt} (`when', `ver')"'
    if `"`note'"' != "" display as text `"Note: `note'"'
    if "`replicates'" != "" {
        display as text "Replicate runs: " as result "`R'" as text ", mean agreement with `answer' " ///
            as result %5.3f `bp'
        display as text "  (lowest " as result %5.3f `min' as text ", highest " as result %5.3f `max' as text ")"
        return scalar band_p = `bp'
        return scalar band_min = `min'
        return scalar band_max = `max'
        return scalar band_R = `R'
    }
    return local file `"`using'"'
    return local frozen "`when'"
    return local note `"`note'"'
    return local datasignature `"`sig'"'
end

* ===========================================================================
* driftcheck describe: what a reference holds, and whether it changed
* ===========================================================================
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

* ===========================================================================
* driftcheck labels: categorical answers against frozen answers
* ===========================================================================
program define _driftcheck_labels, rclass
    version 16.0
    syntax varname using/ , ID(varlist) [MINagree(real -1) ALPha(real 0.05) LEVel(cilevel) ///
        LIST(integer 10) noSTOP SAVing(string asis) ALLOWUNSigned ///
        GOLD(name) HOLDout(name) CANary(name) GAP(real 0.10) ///
        MARGin(name) PROB(name) ///
        LLM(string) FINGERprint(string) TEMPerature(string) SEED(string) PROMPT(string) LOG(string)]
    mata: _driftcheck_names(("using", "saving", "log"))
    _driftcheck_badname `badname'
    if `minagree' != -1 & (`minagree' < 0 | `minagree' > 1) {
        display as error "minagree() must be between 0 and 1"
        exit 198
    }
    if `list' < 0 {
        display as error "list() must be 0 or more"
        exit 198
    }
    if `alpha' <= 0 | `alpha' >= 0.5 {
        display as error "alpha() must be between 0 and 0.5"
        exit 198
    }
    if "`prob'" != "" & "`gold'" == "" {
        display as error "prob() needs gold(): the Brier score compares stated probabilities"
        display as error "with the checked answers"
        exit 198
    }
    local var `varlist'
    _driftcheck_outputs `"`log'"' `"`saving'"' `"`using'"' `"`prompt'"'
    capture isid `id'
    if _rc {
        display as error "id() does not identify the rows in memory uniquely"
        exit 459
    }
    local isstr = substr("`: type `var''", 1, 3) == "str"

    preserve
    tempvar ref
    * a variable may be named in more than one option: bring it over once
    local extras `gold' `holdout' `canary' `margin' `prob'
    local extras : list uniq extras
    _driftcheck_merge `"`using'"' "`id'" `var' `ref' "`extras'"
    foreach o in gold holdout canary margin prob {
        if "``o''" != "" {
            local j : list posof "``o''" in extras
            local r`o' _dcr`j'
        }
    }
    local changed = r(changed)
    local signed = r(signed)
    foreach c in llm fingerprint temperature seed prompt band_var band_p band_min band_max band_R base {
        local r_`c' `"`r(`c')'"'
    }
    capture noisily _driftcheck_refcheck `changed' `signed' "`allowunsigned'"
    if _rc {
        local rc = _rc
        restore
        exit `rc'
    }
    if `minagree' == -1 & "`r_band_p'" == "" {
        restore
        display as error "set minagree(), or freeze the reference with replicates() so driftcheck can judge"
        display as error "drift against the LLM's own run-to-run variation"
        exit 198
    }
    local rstr = substr("`: type `ref''", 1, 3) == "str"
    if `isstr' != `rstr' {
        restore
        display as error "`var' is a string in one file and numeric in the other"
        exit 109
    }
    * a code such as .1 stored as float in one file and as double in the other is
    * the same code; codes of the same type are compared exactly
    local eqref "`var' == `ref'"
    local eqgold "`var' == `rgold'"
    local eqgold0 "`ref' == `rgold'"
    if !`isstr' {
        local fv = "`: type `var''" == "float"
        local fr = "`: type `ref''" == "float"
        if `fv' != `fr' local eqref "(`eqref' | (`var' != int(`var') & float(`var') == float(`ref')))"
        if "`gold'" != "" {
            local fg = "`: type `rgold''" == "float"
            if `fv' != `fg' local eqgold "(`eqgold' | (`var' != int(`var') & float(`var') == float(`rgold')))"
            if `fr' != `fg' local eqgold0 "(`eqgold0' | (`ref' != int(`ref') & float(`ref') == float(`rgold')))"
        }
    }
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
    quietly replace `status' = "same"    if _merge == 3 & !`mnew' & `eqref'
    quietly replace `status' = "changed" if _merge == 3 & !`mnew' & `status' == ""
    quietly replace `status' = "same"    if _merge == 3 & `mnew' & `mref'

    quietly count if _merge != 1
    local N = r(N)
    quietly count if _merge == 3
    if r(N) == 0 {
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
    _driftcheck_ci `N' `nsame' `level'
    local wlb = r(wlb)
    local wub = r(wub)
    local elb = r(elb)
    local eub = r(eub)
    local diffub = r(diffub)

    * kappa and Gwet's AC1 over the rows answered both times
    tempvar cnew cref both
    quietly generate byte `both' = _merge == 3 & !`mnew' & !`mref'
    if `isstr' {
        tempname lbl
        quietly encode `ref' if `both', generate(`cref') label(`lbl')
        quietly encode `var' if `both', generate(`cnew') label(`lbl')
    }
    else {
        quietly generate double `cref' = `ref' if `both'
        quietly generate double `cnew' = `var' if `both'
        if `fv' != `fr' {
            quietly replace `cref' = float(`cref') if `cref' != int(`cref')
            quietly replace `cnew' = float(`cnew') if `cnew' != int(`cnew')
        }
    }
    local kappa = .
    local ac1 = .
    local p_sm = .
    quietly count if `both'
    local nboth = r(N)
    if `nboth' > 1 {
        capture quietly kap `cref' `cnew'
        if !_rc local kappa = r(kappa)
        quietly levelsof `cref' if `both', local(c1)
        quietly levelsof `cnew' if `both', local(c2)
        local cats : list c1 | c2
        local K : word count `cats'
        if `K' > 1 {
            quietly count if `both' & `cref' == `cnew'
            local pa = r(N) / `nboth'
            local pe 0
            foreach c of local cats {
                * the text of a decimal code may differ from the stored value in its last digit
                quietly count if `both' & (`cref' == `c' | (`cref' != int(`cref') & reldif(`cref', `c') < 1e-14))
                local p1 = r(N) / `nboth'
                quietly count if `both' & (`cnew' == `c' | (`cnew' != int(`cnew') & reldif(`cnew', `c') < 1e-14))
                local p2 = r(N) / `nboth'
                local pi = (`p1' + `p2') / 2
                local pe = `pe' + `pi' * (1 - `pi')
            }
            local pe = `pe' / (`K' - 1)
            local ac1 = (`pa' - `pe') / (1 - `pe')
            capture quietly symmetry `cref' `cnew' if `both'
            if !_rc local p_sm = r(p_sm)
        }
    }

    local ltxt = strofreal(`level', "%9.0g")
    display as text "Answers compared: " as result `N' as text " rows on " as result "`id'"
    display as text "  same:    " as result %6.0f `nsame' as text "  (" ///
        as result strtrim(string(100*`agree', "%5.1f")) as text "%; `ltxt'% CI " ///
        as result strtrim(string(100*`wlb', "%5.1f")) as text " to " ///
        as result strtrim(string(100*`wub', "%5.1f")) as text "%, Wilson)"
    display as text "  changed: " as result %6.0f `nchanged'
    display as text "  missing: " as result %6.0f `nmissing' as text "  (answered before, not now)"
    if `nnew' display as text "  new:     " as result %6.0f `nnew' as text "  (rows not in the reference; not compared)"
    if `kappa' < . display as text "  kappa:   " as result %6.3f `kappa' as text "    AC1: " as result %6.3f `ac1'
    if `nchanged' == 0 & `nmissing' == 0 {
        display as text "  With `N' rows and no changes, change rates up to " as result ///
            strtrim(string(100*`diffub', "%5.1f")) as text "% cannot be ruled out"
        display as text "  (one-sided `ltxt'% exact bound)."
    }

    if `nchanged' {
        display as text _n "Changed answers (reference -> now):"
        tempvar pair
        if `isstr' quietly generate `pair' = `ref' + " -> " + `var' if `status' == "changed"
        else       quietly generate `pair' = string(`ref') + " -> " + string(`var') if `status' == "changed"
        * text goes from the data to display, never through a macro, so a
        * dollar sign or a backtick in an answer is shown as it is
        tempvar pairn
        quietly bysort `pair' (`id'): generate long `pairn' = _N if _n == 1 & `status' == "changed"
        forvalues i = 1/`=_N' {
            if `pairn'[`i'] < . {
                display as text "  " as result %5.0f `pairn'[`i'] as text "  " `pair'[`i']
            }
        }
        if `list' > 0 {
            display as text _n "First changed rows:"
            quietly sort `id'
            local shown 0
            forvalues i = 1/`=_N' {
                if `shown' < `list' & `status'[`i'] == "changed" {
                    _driftcheck_idtext `i' "`id'"
                    display as text "  `id' " r(text) ":  " as result `pair'[`i']
                    local ++shown
                }
            }
        }
        if `p_sm' < . & `p_sm' < `alpha' {
            display as text _n "  warning: the changes lean one way; the shares of the codes differ"
            display as text "  between the reference and now (Stuart-Maxwell p = " as result %5.3f `p_sm' as text ")"
        }
    }

    * checks that the overall agreement can hide
    local nwarn 0
    local stopwhy ""
    if "`gold'" != "" {
        tempvar g
        if `isstr' quietly generate byte `g' = trim(`rgold') != ""
        else       quietly generate byte `g' = !missing(`rgold')
        quietly count if `g' & _merge == 3
        local ng = r(N)
        if `ng' {
            quietly count if `g' & _merge == 3 & `eqgold' & !`mnew'
            local gold_now = r(N) / `ng'
            quietly count if `g' & _merge == 3 & `eqgold0' & !`mref'
            local gold_ref = r(N) / `ng'
            display as text _n "Checked answers (gold), `ng' rows:"
            display as text "  reference matches gold: " as result %5.3f `gold_ref'
            display as text "  now matches gold:       " as result %5.3f `gold_now'
            return scalar gold_now = `gold_now'
            return scalar gold_ref = `gold_ref'
            if "`prob'" != "" {
                tempvar bn br
                quietly generate double `bn' = (`prob' - (`eqgold'))^2 if `g' & _merge == 3 & !missing(`prob')
                quietly generate double `br' = (`rprob' - (`eqgold0'))^2 if `g' & _merge == 3 & !missing(`rprob')
                quietly summarize `bn', meanonly
                local brier_now = r(mean)
                quietly summarize `br', meanonly
                local brier_ref = r(mean)
                display as text "  Brier score, reference: " as result %6.4f `brier_ref' ///
                    as text "   now: " as result %6.4f `brier_now' as text "  (lower is better)"
                return scalar brier_now = `brier_now'
                return scalar brier_ref = `brier_ref'
            }
        }
    }
    if "`holdout'" != "" {
        quietly count if _merge == 3 & `rholdout' == 1
        local nh = r(N)
        quietly count if _merge == 3 & `rholdout' != 1
        local nw = r(N)
        if `nh' & `nw' {
            quietly count if _merge == 3 & `rholdout' == 1 & `status' == "same"
            local ah = r(N) / `nh'
            quietly count if _merge == 3 & `rholdout' != 1 & `status' == "same"
            local aw = r(N) / `nw'
            display as text _n "Sealed holdout: agreement " as result %5.3f `ah' as text " on `nh' holdout rows, " ///
                as result %5.3f `aw' as text " on the other `nw'"
            if `aw' - `ah' > `gap' {
                display as text "  warning: agreement is higher on the rows used to develop the prompt than on"
                display as text "  the holdout rows; the prompt may fit the reference rather than the task"
                local ++nwarn
            }
            return scalar agree_holdout = `ah'
            return scalar agree_working = `aw'
        }
    }
    if "`canary'" != "" {
        quietly count if _merge != 1 & `rcanary' == 1
        local nc = r(N)
        quietly count if _merge != 1 & `rcanary' == 1 & `status' != "same"
        local ncf = r(N)
        if `nc' {
            display as text _n "Canary rows: " as result `nc' as text ", failed " as result `ncf'
            if `ncf' {
                display as text "  warning: a canary row has an unambiguous answer and the LLM missed it;"
                display as text "  the way the LLM follows instructions may have changed"
                local ++nwarn
            }
        }
        return scalar canary_failed = `ncf'
    }
    if "`margin'" != "" {
        capture confirm numeric variable `margin'
        if _rc {
            display as error "margin(): `margin' must be a numeric variable in memory and in the reference"
            restore
            exit 109
        }
        tempvar dm
        quietly generate double `dm' = `margin' - `rmargin' if _merge == 3 & `status' == "same"
        quietly summarize `margin' if _merge == 3 & `status' == "same", detail
        local mnow = r(p50)
        quietly summarize `rmargin' if _merge == 3 & `status' == "same", detail
        local mref = r(p50)
        quietly count if !missing(`dm')
        if r(N) > 5 {
            quietly signrank `margin' = `rmargin' if !missing(`dm')
            local zm = r(z)
            local pm = normal(`zm')
            display as text _n "Margins on unchanged answers: median " as result %6.3f `mref' ///
                as text " in the reference, " as result %6.3f `mnow' as text " now"
            if `pm' < `alpha' {
                display as text "  warning: the LLM is less sure of the same answers than before (one-sided"
                display as text "  signed-rank p = " as result %5.3f `pm' as text "); answers near the boundary may flip next"
                local ++nwarn
            }
            return scalar margin_p = `pm'
        }
    }

    * instrument settings recorded now against those stored at freeze
    _driftcheck_meta, llm(`"`llm'"') fingerprint(`"`fingerprint'"') temperature(`"`temperature'"') ///
        seed(`"`seed'"') prompt(`"`prompt'"') r_llm(`"`r_llm'"') r_fingerprint(`"`r_fingerprint'"') ///
        r_temperature(`"`r_temperature'"') r_seed(`"`r_seed'"') r_prompt(`"`r_prompt'"')
    local nwarn = `nwarn' + r(nwarn)

    if `"`saving'"' != "" {
        keep `id' `ref' `var' `status'
        * <var>_ref (shortened to fit 32 characters) and status, each with
        * leading underscores added if it would clash with an id or the variable
        local taken `id' `var'
        local refname = substr("`var'", 1, 28) + "_ref"
        local newnames
        foreach nm in `refname' status {
            local out `nm'
            while `: list out in taken' {
                local out = substr("_`out'", 1, 32)
            }
            local taken `taken' `out'
            local newnames `newnames' `out'
        }
        tokenize `newnames'
        rename `ref' `1'
        rename `status' `2'
        label variable `1' "answer in the frozen reference"
        label variable `var' "answer now"
        label variable `2' "same, changed, missing (now), or new row"
        quietly save `saving'
    }
    restore

    * the decision: a fixed minimum, the replicate-run test, or both
    local fail 0
    local high 0
    if `minagree' != -1 & `agree' < `minagree' local fail 1
    if "`r_band_p'" != "" {
        local p0 = `r_band_p'
        local plow = cond(`nsame' == 0, binomialp(`N', 0, `p0'), 1 - binomialtail(`N', `nsame' + 1, `p0'))
        local phigh = binomialtail(`N', `nsame', `p0')
        display as text _n "Against `r_band_R' replicate runs (mean agreement " as result %5.3f `p0' as text "):"
        display as text "  chance of agreement this low or lower:  " as result %6.4f `plow'
        display as text "  chance of agreement this high or higher: " as result %6.4f `phigh'
        if `plow' < `alpha' local fail 1
        if `p0' < 1 & `phigh' < `alpha' {
            display as text "  warning: agreement is higher than the replicate runs make likely; check"
            display as text "  whether the answers came from a cache or a saved earlier run"
            local high 1
            local ++nwarn
        }
        return scalar p_low = `plow'
        return scalar p_high = `phigh'
        return scalar band_p = `p0'
    }

    return scalar N = `N'
    return scalar same = `nsame'
    return scalar changed = `nchanged'
    return scalar missing = `nmissing'
    return scalar new = `nnew'
    return scalar agree = `agree'
    return scalar agree_lb = `wlb'
    return scalar agree_ub = `wub'
    return scalar agree_lb_exact = `elb'
    return scalar agree_ub_exact = `eub'
    return scalar diff_ub = `diffub'
    return scalar kappa = `kappa'
    return scalar ac1 = `ac1'
    return scalar p_sm = `p_sm'
    return scalar minagree = cond(`minagree' == -1, ., `minagree')
    return scalar warnings = `nwarn'
    return scalar too_high = `high'

    local st = cond(`fail', "stop", cond(`nwarn', "warn", "pass"))
    if `"`log'"' != "" {
        _driftcheck_ledger `"`log'"' "labels `var'" `"`r_base'"' `"`llm'"' `"`fingerprint'"' `N' ///
            "agree=`=strofreal(`agree', "%6.4f")'" "`st'" "changed=`nchanged' missing=`nmissing' warnings=`nwarn'"
    }
    local mtxt = strofreal(`minagree', "%12.0g")
    if substr("`mtxt'", 1, 1) == "." local mtxt "0`mtxt'"
    if `fail' {
        display as text ""
        if `minagree' != -1 & `agree' < `minagree' local why "agreement `=strofreal(`agree', "%5.3f")' is below minagree(`mtxt')"
        else local why "agreement `=strofreal(`agree', "%5.3f")' is lower than the replicate runs make likely"
        if "`stop'" == "" {
            display as error "driftcheck stops: `why'"
            exit 9
        }
        display as text "`why'; not stopping (nostop)"
    }
    else if `minagree' != -1 display as text _n "Agreement " as result %5.3f `agree' as text " meets minagree(`mtxt')."
    else display as text _n "Agreement " as result %5.3f `agree' as text " is within the replicate runs' variation."
end

* ===========================================================================
* driftcheck values: numbers against frozen numbers, within a tolerance
* ===========================================================================
program define _driftcheck_values, rclass
    version 16.0
    syntax varname(numeric) using/ , ID(varlist) [TOLerance(real 1e-6) LIST(integer 10) noSTOP ///
        SAVing(string asis) ALLOWUNSigned DIGits(integer -1) ALPha(real 0.05) ///
        LLM(string) FINGERprint(string) TEMPerature(string) SEED(string) PROMPT(string) LOG(string)]
    mata: _driftcheck_names(("using", "saving", "log"))
    _driftcheck_badname `badname'
    if `tolerance' < 0 {
        display as error "tolerance() must be 0 or more"
        exit 198
    }
    if `list' < 0 {
        display as error "list() must be 0 or more"
        exit 198
    }
    local var `varlist'
    _driftcheck_outputs `"`log'"' `"`saving'"' `"`using'"' `"`prompt'"'
    capture isid `id'
    if _rc {
        display as error "id() does not identify the rows in memory uniquely"
        exit 459
    }
    preserve
    tempvar ref
    _driftcheck_merge `"`using'"' "`id'" `var' `ref'
    local changed = r(changed)
    local signed = r(signed)
    foreach c in llm fingerprint temperature seed prompt base {
        local r_`c' `"`r(`c')'"'
    }
    capture noisily _driftcheck_refcheck `changed' `signed' "`allowunsigned'"
    if _rc {
        local rc = _rc
        restore
        exit `rc'
    }
    capture confirm numeric variable `ref'
    if _rc {
        restore
        display as error "`var' is a string in the reference"
        exit 109
    }
    tempvar diff status
    quietly generate double `diff' = `var' - `ref' if _merge == 3
    * .346 - .345 is .0010000000000000009 in double precision; a difference equal
    * to the tolerance is within it, so allow for the rounding of stored decimals
    tempvar limit slack
    local eps = cond("`: type `var''" == "float" | "`: type `ref''" == "float", 2^-23, 2^-51)
    quietly generate double `limit' = `tolerance' * max(1, abs(`ref')) if _merge == 3
    quietly generate double `slack' = `eps' * max(abs(`var'), abs(`ref')) if _merge == 3
    quietly replace `limit' = `limit' + `slack' if `slack' < .01 * `limit'
    quietly generate str9 `status' = ""
    quietly replace `status' = "new row" if _merge == 1
    quietly replace `status' = "missing" if _merge == 2
    quietly replace `status' = "same" if _merge == 3 & missing(`var') & missing(`ref')
    quietly replace `status' = "missing" if _merge == 3 & missing(`var') & !missing(`ref')
    quietly replace `status' = "within" if _merge == 3 & !missing(`var', `ref') & ///
        abs(`diff') <= `limit'
    quietly replace `status' = "outside" if _merge == 3 & `status' == ""
    quietly count if _merge != 1
    local N = r(N)
    quietly count if _merge == 3
    if r(N) == 0 {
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
        display as text "  " %-22s abbrev("`id'", 22) " " %12s "reference" " " %12s "now" " " %12s "difference"
        quietly sort `id'
        local shown 0
        forvalues i = 1/`=_N' {
            if `shown' < `list' & inlist(`status'[`i'], "outside", "missing") {
                _driftcheck_idtext `i' "`id'"
                display as text "  " %-22s abbrev(r(text), 22) as result ///
                    " " %12.0g `ref'[`i'] " " %12.0g `var'[`i'] " " %12.0g `diff'[`i']
                local ++shown
            }
        }
    }

    * digit checks: numbers typed or estimated rather than computed tend to end
    * in 0 or 5 and to favor some final digits
    local nwarn 0
    if `digits' >= 0 {
        tempvar dn dr
        quietly generate byte `dn' = mod(round(abs(`var') * 10^`digits'), 10) if _merge == 3 & !missing(`var')
        quietly generate byte `dr' = mod(round(abs(`ref') * 10^`digits'), 10) if _merge == 3 & !missing(`ref')
        quietly count if !missing(`dn')
        local nd = r(N)
        quietly count if inlist(`dn', 0, 5)
        local hn = r(N)
        quietly count if !missing(`dr')
        local ndr = r(N)
        quietly count if inlist(`dr', 0, 5)
        local hr = r(N)
        display as text _n "Final digit at `digits' decimal places, values ending in 0 or 5:"
        display as text "  reference " as result `hr' as text " of " as result `ndr' as text ", now " ///
            as result `hn' as text " of " as result `nd'
        if `nd' & `ndr' {
            quietly tabi `hr' `=`ndr'-`hr'' \ `hn' `=`nd'-`hn'', exact
            * every value, or none, ends in 0 or 5 both times: no difference
            local pheap = cond(missing(r(p_exact)), 1, r(p_exact))
            if `hn'/`nd' > `hr'/`ndr' & `pheap' < `alpha' {
                display as text "  warning: more values now end in 0 or 5 (Fisher exact p = " as result %5.3f `pheap' ///
                    as text ");"
                display as text "  check whether values were rounded or estimated rather than computed"
                local ++nwarn
            }
            return scalar p_heap = `pheap'
            return scalar heap_now = `hn'/`nd'
            return scalar heap_ref = `hr'/`ndr'
        }
        * the final-digit and first-digit tests warn only when the values now
        * depart and the reference values did not
        if `nd' >= 30 & `ndr' >= 30 {
            foreach w in now ref {
                local dv = cond("`w'" == "now", "`dn'", "`dr'")
                quietly count if !missing(`dv')
                local e = r(N) / 10
                local chi 0
                forvalues d = 0/9 {
                    quietly count if `dv' == `d'
                    local chi = `chi' + (r(N) - `e')^2 / `e'
                }
                local pl_`w' = chi2tail(9, `chi')
            }
            display as text "  final digits evenly spread? p = " as result %5.3f `pl_ref' ///
                as text " in the reference, " as result %5.3f `pl_now' as text " now"
            if `pl_now' < `alpha' & `pl_ref' >= `alpha' {
                display as text "  warning: the final digits now are uneven, and in the reference they were not"
                local ++nwarn
            }
            return scalar p_lastdigit = `pl_now'
            return scalar p_lastdigit_ref = `pl_ref'
        }
        quietly summarize `var' if _merge == 3 & `var' > 0, meanonly
        local okn = r(N) >= 50 & r(min) > 0 & log10(r(max)) - log10(r(min)) >= 2
        quietly summarize `ref' if _merge == 3 & `ref' > 0, meanonly
        local okr = r(N) >= 50 & r(min) > 0 & log10(r(max)) - log10(r(min)) >= 2
        if `okn' & `okr' {
            foreach w in now ref {
                local xv = cond("`w'" == "now", "`var'", "`ref'")
                tempvar fd
                * first digit from the scientific-notation text: floor(x / 10^floor(log10(x)))
                * is off by one for values such as 0.3 and 1000 because of rounding
                quietly generate byte `fd' = real(substr(string(`xv', "%21.15e"), 1, 1)) if _merge == 3 & `xv' > 0 & !missing(`xv')
                quietly count if !missing(`fd')
                local nb = r(N)
                local chi 0
                forvalues d = 1/9 {
                    quietly count if `fd' == `d'
                    local e = `nb' * log10(1 + 1/`d')
                    local chi = `chi' + (r(N) - `e')^2 / `e'
                }
                local pb_`w' = chi2tail(8, `chi')
                drop `fd'
            }
            display as text "  first digits follow Benford's law? p = " as result %5.3f `pb_ref' ///
                as text " in the reference, " as result %5.3f `pb_now' as text " now"
            if `pb_now' < `alpha' & `pb_ref' >= `alpha' {
                display as text "  warning: the first digits now depart from Benford's law, and in the reference they did not"
                local ++nwarn
            }
            return scalar p_benford = `pb_now'
            return scalar p_benford_ref = `pb_ref'
        }
    }
    _driftcheck_meta, llm(`"`llm'"') fingerprint(`"`fingerprint'"') temperature(`"`temperature'"') ///
        seed(`"`seed'"') prompt(`"`prompt'"') r_llm(`"`r_llm'"') r_fingerprint(`"`r_fingerprint'"') ///
        r_temperature(`"`r_temperature'"') r_seed(`"`r_seed'"') r_prompt(`"`r_prompt'"')
    local nwarn = `nwarn' + r(nwarn)

    if `"`saving'"' != "" {
        keep `id' `ref' `var' `diff' `status'
        * names for the saved columns: <var>_ref, difference and status, each
        * with leading underscores added if it would clash with an id or the
        * variable, and <var>_ref shortened to fit 32 characters
        local taken `id' `var'
        local refname = substr("`var'", 1, 28) + "_ref"
        local newnames
        foreach nm in `refname' difference status {
            local out `nm'
            while `: list out in taken' {
                local out = substr("_`out'", 1, 32)
            }
            local taken `taken' `out'
            local newnames `newnames' `out'
        }
        tokenize `newnames'
        rename `ref' `1'
        rename `diff' `2'
        rename `status' `3'
        label variable `1' "value in the frozen reference"
        label variable `var' "value now"
        label variable `2' "now minus reference"
        label variable `3' "within, outside, same (both missing), missing (now), or new row"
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
    return scalar warnings = `nwarn'

    local st = cond(`nfail', "stop", cond(`nwarn', "warn", "pass"))
    if `"`log'"' != "" {
        _driftcheck_ledger `"`log'"' "values `var'" `"`r_base'"' `"`llm'"' `"`fingerprint'"' `N' ///
            "maxdiff=`=strofreal(`maxdiff', "%10.0g")'" "`st'" "outside=`nout' missing=`nmissing' warnings=`nwarn'"
    }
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

* ===========================================================================
* driftcheck estimates: the last estimation results against frozen ones
* ===========================================================================
program define _driftcheck_estimates, rclass
    version 16.0
    gettoken first rest : 0, parse(" ,")
    if "`first'" == "freeze" {
        _driftcheck_est_freeze `macval(rest)'
        return add
        exit
    }
    syntax using/ [, TOLerance(real 1e-6) SEratio(real 0.10) LEVel(cilevel) LIST(integer 10) ///
        noSTOP ALLOWUNSigned LOG(string)]
    mata: _driftcheck_names(("using", "log"))
    _driftcheck_badname `badname'
    if `"`e(cmd)'"' == "" {
        display as error "no estimation results in memory"
        exit 301
    }
    _driftcheck_outputs `"`log'"'
    local cmd `"`e(cmd)'"'
    local N_now = e(N)
    local ll_now = cond(missing(e(ll)), ., e(ll))
    capture local conv_now = e(converged)
    if "`conv_now'" == "" local conv_now .
    capture local ic_now = e(ic)
    if "`ic_now'" == "" local ic_now .
    tempname b V
    matrix `b' = e(b)
    matrix `V' = e(V)
    local names : colfullnames `b'
    local k = colsof(`b')
    mata: st_local("cond_now", strofreal(_driftcheck_cond(st_matrix("`V'")), "%18.0g"))

    preserve
    quietly {
        clear
        set obs `k'
        generate str244 term = ""
        generate double b = .
        generate double se = .
        local i 0
        foreach n of local names {
            local ++i
            replace term = `"`n'"' in `i'
            replace b = `b'[1, `i'] in `i'
            replace se = sqrt(`V'[`i', `i']) in `i'
        }
        tempfile cur
        save `"`cur'"'
    }
    _driftcheck_load `"`using'"' "brief"
    local changed = r(changed)
    local signed = r(signed)
    local base `"`r(base)'"'
    capture noisily _driftcheck_refcheck `changed' `signed' "`allowunsigned'"
    if _rc {
        local rc = _rc
        restore
        exit `rc'
    }
    local cmd_ref : char _dta[driftcheck_cmd]
    local N_ref : char _dta[driftcheck_N]
    local ll_ref : char _dta[driftcheck_ll]
    local conv_ref : char _dta[driftcheck_converged]
    local ic_ref : char _dta[driftcheck_ic]
    local cond_ref : char _dta[driftcheck_cond]
    if `"`cmd_ref'"' == "" {
        restore
        display as error "the reference was not saved by driftcheck estimates freeze"
        exit 198
    }
    rename b b_ref
    rename se se_ref
    quietly merge 1:1 term using `"`cur'"'
    quietly count if _merge != 3
    local nterm = r(N)
    tempvar out seout sig1 sig2
    local z = invnormal(1 - (100 - `level') / 200)
    quietly generate byte `out' = _merge == 3 & !(abs(b - b_ref) <= `tolerance' * max(1, abs(b_ref)))
    quietly generate byte `seout' = _merge == 3 & se_ref > 0 & !missing(se_ref) & ///
        abs(se / se_ref - 1) > `seratio'
    quietly generate byte `sig1' = abs(b_ref / se_ref) > `z' if _merge == 3 & se_ref > 0 & !missing(se_ref)
    quietly generate byte `sig2' = abs(b / se) > `z' if _merge == 3 & se > 0 & !missing(se)
    quietly count if `out'
    local nb = r(N)
    quietly count if `seout'
    local nse = r(N)
    quietly count if _merge == 3 & sign(b) != sign(b_ref) & b != 0 & b_ref != 0
    local nsign = r(N)
    quietly count if !missing(`sig1', `sig2') & `sig1' != `sig2'
    local nsig = r(N)
    quietly count if (b != 0 & !missing(b)) | (b_ref != 0 & !missing(b_ref))
    local nunion = r(N)
    quietly count if b != 0 & !missing(b) & b_ref != 0 & !missing(b_ref)
    local jac = cond(`nunion', r(N) / `nunion', 1)

    display as text "Estimates compared: " as result `"`cmd'"' as text " against " as result `"`cmd_ref'"' ///
        as text " in the reference"
    display as text "  observations:       reference " as result `N_ref' as text ", now " as result `N_now'
    if "`conv_ref'" != "." | "`conv_now'" != "." display as text "  converged:          reference " ///
        as result "`conv_ref'" as text ", now " as result "`conv_now'" as text "   iterations: " ///
        as result "`ic_ref'" as text " and " as result "`ic_now'"
    if "`ll_ref'" != "." display as text "  log likelihood:     reference " as result %12.0g `ll_ref' ///
        as text ", now " as result %12.0g `ll_now'
    display as text "  coefficients outside tolerance: " as result `nb' as text " of " as result `=_N - `nterm''
    display as text "  standard errors off by more than " as result strofreal(100*`seratio', "%4.0f") ///
        as text "%: " as result `nse'
    display as text "  sign changes: " as result `nsign' as text "   significance changes at " ///
        as result "`level'" as text "%: " as result `nsig'
    display as text "  terms in one result only: " as result `nterm' ///
        as text "   overlap of nonzero terms (Jaccard): " as result %5.3f `jac'
    display as text "  condition number of V: reference " as result %10.3g `cond_ref' ///
        as text ", now " as result %10.3g `cond_now'
    if `nb' | `nse' {
        display as text _n "Terms that differ (first `list'):"
        display as text "  " %-26s "term" " " %12s "b ref" " " %12s "b now" " " %10s "SE ratio"
        local shown 0
        forvalues i = 1/`=_N' {
            if `shown' < `list' & (`out'[`i'] | `seout'[`i']) {
                display as text "  " %-26s abbrev(term[`i'], 26) as result " " %12.0g b_ref[`i'] ///
                    " " %12.0g b[`i'] " " %10.3f se[`i'] / se_ref[`i']
                local ++shown
            }
        }
    }
    restore

    local fail = `nb' | `nse' | `nterm' | (`N_now' != `N_ref')
    if "`conv_ref'" == "1" & "`conv_now'" == "0" local fail 1
    local nwarn = (`nsign' > 0) + (`nsig' > 0) + (`cond_now' > 10 * `cond_ref' & `cond_ref' < .)
    if `cond_now' > 10 * `cond_ref' & `cond_ref' < . {
        display as text "  warning: V is much closer to singular than in the reference; check for"
        display as text "  collinearity or separation"
    }
    return scalar N_terms_outside = `nb'
    return scalar N_se_outside = `nse'
    return scalar sign_changes = `nsign'
    return scalar sig_changes = `nsig'
    return scalar terms_unmatched = `nterm'
    return scalar jaccard = `jac'
    return scalar cond_now = `cond_now'
    local st = cond(`fail', "stop", cond(`nwarn', "warn", "pass"))
    if `"`log'"' != "" {
        _driftcheck_ledger `"`log'"' "estimates `cmd'" `"`base'"' "" "" `N_now' ///
            "outside=`nb'" "`st'" "se=`nse' sign=`nsign' sig=`nsig' unmatched=`nterm'"
    }
    if `fail' {
        display as text ""
        if "`stop'" == "" {
            display as error "driftcheck stops: the estimates differ from the reference"
            exit 9
        }
        display as text "the estimates differ from the reference; not stopping (nostop)"
    }
    else display as text _n "The estimates match the reference within tolerance."
end

program define _driftcheck_est_freeze, rclass
    syntax using/ [, NOTE(string) REPLACE]
    mata: _driftcheck_names("using")
    _driftcheck_badname `badname'
    if `"`e(cmd)'"' == "" {
        display as error "no estimation results in memory"
        exit 301
    }
    mata: st_local("sfx", pathsuffix(st_local("using")))
    if "`sfx'" == "" local using `"`using'.dta"'
    tempname b V
    matrix `b' = e(b)
    matrix `V' = e(V)
    local names : colfullnames `b'
    local k = colsof(`b')
    local cmd `"`e(cmd)'"'
    local N = e(N)
    local ll = cond(missing(e(ll)), ., e(ll))
    capture local conv = e(converged)
    if "`conv'" == "" local conv .
    capture local ic = e(ic)
    if "`ic'" == "" local ic .
    mata: st_local("cnd", strofreal(_driftcheck_cond(st_matrix("`V'")), "%18.0g"))
    preserve
    quietly {
        clear
        set obs `k'
        generate str244 term = ""
        generate double b = .
        generate double se = .
        local i 0
        foreach n of local names {
            local ++i
            replace term = `"`n'"' in `i'
            replace b = `b'[1, `i'] in `i'
            replace se = sqrt(`V'[`i', `i']) in `i'
        }
        char _dta[driftcheck_cmd] `"`cmd'"'
        char _dta[driftcheck_N] "`N'"
        char _dta[driftcheck_ll] "`=strofreal(`ll', "%18.0g")'"
        char _dta[driftcheck_converged] "`conv'"
        char _dta[driftcheck_ic] "`ic'"
        char _dta[driftcheck_cond] "`cnd'"
    }
    _driftcheck_freeze using `"`using'"', note(`"`note'"') `replace'
    restore
    return add
end

* ===========================================================================
* driftcheck weights: summaries of a weight variable against frozen ones
* ===========================================================================
program define _driftcheck_weights, rclass
    version 16.0
    gettoken first rest : 0, parse(" ,")
    local freeze = "`first'" == "freeze"
    if `freeze' {
        local 0 `"`macval(rest)'"'
    }
    syntax varname(numeric) [if] [in] using/ [, MARGins(varlist numeric) TOLerance(real 1e-6) ///
        ESSdrop(real 0.10) MAXratio(real 2) NOTE(string) REPLACE noSTOP ALLOWUNSigned LOG(string)]
    mata: _driftcheck_names(("using", "log"))
    _driftcheck_badname `badname'
    marksample touse
    _driftcheck_outputs `"`log'"'
    local w `varlist'
    local margins : list uniq margins
    quietly count if `touse' & `w' < 0
    if r(N) {
        display as error "`w' has negative values"
        exit 402
    }
    quietly summarize `w' if `touse', detail
    local n = r(N)
    local sumw = r(sum)
    local maxw = r(max)
    local p99 = r(p99)
    local cv = r(sd) / r(mean)
    if `n' == 0 | `sumw' == 0 {
        display as error "no observations with a positive weight"
        exit 2000
    }
    tempvar w2
    quietly generate double `w2' = `w'^2 if `touse'
    quietly summarize `w2', meanonly
    local ess = `sumw'^2 / r(sum)
    display as text "Weights " as result "`w'" as text ": n " as result `n' as text ", sum " ///
        as result strtrim(string(`sumw', "%12.0g"))
    display as text "  Kish effective sample size " as result strtrim(string(`ess', "%9.1f")) as text " (" ///
        as result strtrim(string(100*`ess'/`n', "%5.1f")) as text "% of n)"
    display as text "  largest weight " as result strtrim(string(`maxw', "%10.0g")) as text ", 99th percentile " ///
        as result strtrim(string(`p99', "%10.0g")) as text ", CV " as result %5.3f `cv'

    * weighted shares of each category of each margin variable
    preserve
    quietly keep if `touse'
    tempfile cur
    quietly {
        tempname post
        tempfile shares
        postfile `post' str32 margin double(level share) using `"`shares'"'
        tempname tot lev shr
        summarize `w', meanonly
        scalar `tot' = r(sum)
        foreach m of local margins {
            * group codes, so float codes such as 0.1 match their own rows
            tempvar g
            egen long `g' = group(`m')
            summarize `g', meanonly
            local ng = r(max)
            if `ng' == . local ng 0
            forvalues j = 1/`ng' {
                summarize `m' if `g' == `j', meanonly
                scalar `lev' = r(min)
                summarize `w' if `g' == `j', meanonly
                scalar `shr' = r(sum) / `tot'
                post `post' ("`m'") (`lev') (`shr')
            }
            drop `g'
        }
        postclose `post'
        use `"`shares'"', clear
        set obs `=_N + 6'
        replace margin = "_summary" in `=_N-5'/l
        replace level = _n - (_N - 6) in `=_N-5'/l
        replace share = `n' in `=_N-5'
        replace share = `sumw' in `=_N-4'
        replace share = `ess' in `=_N-3'
        replace share = `maxw' in `=_N-2'
        replace share = `cv' in `=_N-1'
        replace share = `p99' in `=_N'
    }
    if `freeze' {
        char _dta[driftcheck_weights] "`w'"
        _driftcheck_freeze using `"`using'"', note(`"`note'"') `replace'
        restore
        return scalar ess = `ess'
        exit
    }
    rename share now
    quietly save `"`cur'"'
    _driftcheck_load `"`using'"' "brief"
    local changed = r(changed)
    local signed = r(signed)
    local base `"`r(base)'"'
    capture noisily _driftcheck_refcheck `changed' `signed' "`allowunsigned'"
    if _rc {
        local rc = _rc
        restore
        exit `rc'
    }
    rename share ref
    quietly merge 1:1 margin level using `"`cur'"'
    quietly count if margin != "_summary" & (_merge != 3 | abs(now - ref) > `tolerance' * max(1, abs(ref)))
    local nmarg = r(N)
    quietly summarize ref if margin == "_summary" & level == 3, meanonly
    local ess_ref = r(mean)
    quietly summarize ref if margin == "_summary" & level == 1, meanonly
    local n_ref = r(mean)
    quietly summarize ref if margin == "_summary" & level == 4, meanonly
    local max_ref = r(mean)
    display as text "  reference: effective sample size " as result strtrim(string(`ess_ref', "%9.1f")) as text " (" ///
        as result strtrim(string(100*`ess_ref'/`n_ref', "%5.1f")) as text "% of n), largest weight " ///
        as result strtrim(string(`max_ref', "%10.0g"))
    if "`margins'" != "" display as text "  margin shares that differ from the reference: " as result `nmarg'
    if `nmarg' {
        display as text "  " %-20s "margin" %8s "level" %12s "reference" %12s "now"
        forvalues i = 1/`=_N' {
            if margin[`i'] != "_summary" & (_merge[`i'] != 3 | abs(now[`i'] - ref[`i']) > `tolerance' * max(1, abs(ref[`i']))) {
                display as text "  " %-20s margin[`i'] %8.0g level[`i'] as result %12.6f ref[`i'] %12.6f now[`i']
            }
        }
    }
    restore
    local nwarn 0
    local essrel = (`ess'/`n') / (`ess_ref'/`n_ref')
    if 1 - `essrel' > `essdrop' {
        display as text "  warning: the effective sample size fell from " as result ///
            strofreal(100*`ess_ref'/`n_ref', "%5.1f") as text "% to " as result strofreal(100*`ess'/`n', "%5.1f") ///
            as text "% of n;"
        display as text "  a few weights now account for more of each estimate"
        local ++nwarn
    }
    if `maxw' > `maxratio' * `max_ref' {
        display as text "  warning: the largest weight is more than `maxratio' times the largest in the reference"
        local ++nwarn
    }
    return scalar ess = `ess'
    return scalar ess_ref = `ess_ref'
    return scalar margins_differ = `nmarg'
    return scalar warnings = `nwarn'
    local st = cond(`nmarg', "stop", cond(`nwarn', "warn", "pass"))
    if `"`log'"' != "" {
        _driftcheck_ledger `"`log'"' "weights `w'" `"`base'"' "" "" `n' ///
            "ess=`=strofreal(`ess', "%9.1f")'" "`st'" "margins=`nmarg' warnings=`nwarn'"
    }
    if `nmarg' {
        if "`stop'" == "" {
            display as error "driftcheck stops: the weighted margins differ from the reference"
            exit 9
        }
        display as text "the weighted margins differ; not stopping (nostop)"
    }
    else if "`margins'" != "" display as text _n "The weighted margins match the reference."
end

* ===========================================================================
* driftcheck code: random-number settings and stochastic commands in a do-file
* ===========================================================================
program define _driftcheck_code, rclass
    version 16.0
    syntax anything(name=dofile) [, FREEZE(string) COMPARE(string) REPLACE noSTOP ALLOWUNSigned LOG(string)]
    mata: _driftcheck_names(("dofile", "freeze", "compare", "log"))
    _driftcheck_badname `badname'
    local dofile `dofile'
    capture confirm file `"`dofile'"'
    if _rc {
        display as error `"do-file not found: `dofile'"'
        exit 601
    }
    _driftcheck_outputs `"`log'"' `"`freeze'"' `"`dofile'"'
    _driftcheck_tworefs `"`freeze'"' `"`compare'"' compare
    _driftcheck_hash file `"`dofile'"'
    local hash `"`r(hash)'"'
    preserve
    quietly {
        clear
        mata: _driftcheck_readlines(st_local("dofile"))
        if _N == 0 {
            noisily display as error "the do-file is empty"
            exit 2000
        }
        generate long lineno = _n
        replace line = lower(line)
        * Stata 16 and 17 regex read \t as the letter t, so tabs go in as
        * the character itself
        local T = char(9)
        * drop comments: block comments (across lines too), whole-line *
        * and //, and trailing //
        mata: _driftcheck_unblock("line")
        replace line = "" if regexm(line, "^[ `T']*(\*|//)")
        * the line a statement starts on, for statements continued over lines
        generate long stmt = lineno
        replace stmt = stmt[_n-1] if _n > 1 & regexm(line[_n-1], "///")
        replace line = regexr(line, "[ `T']//.*$", "")
        * one flag per kind of statement; a line can carry several (a
        * bootstrap prefix with reps() is both a draw and a reps setting)
        local L line
        generate str80 seed = regexs(2) if regexm(`L', "(^|[ `T':])set[ `T']+seed[ `T']+([^ `T']+)")
        * seed() and rseed() options, as in bootstrap, seed(1): and mi impute
        replace seed = regexs(3) if seed == "" & regexm(`L', "(^|[ `T',(])(r?seed)\(([^)]+)\)")
        generate str20 rng = regexs(1) if regexm(`L', "set[ `T']+rng[ `T']+([a-z0-9]+)")
        generate str20 ver = regexs(1) if regexm(`L', "^[ `T']*version[ `T']+([0-9.]+)")
        generate str20 reps = regexs(1) if regexm(`L', "reps\(([0-9]+)\)")
        * commands count only where a command starts (line start or after a
        * prefix colon), so a variable named sample is not a draw
        local cmds "(^|:)[ `T']*((qui[a-z]*|cap[a-z]*|noi[a-z]*)[ `T']+)*(bootstrap|bsample|simulate|permute|jackknife|sample|splitsample|drawnorm|corr2data|bayesmh|mi[ `T']+impute)([ `T',:]|$)"
        local fns "(^|[^a-z_])(runiform|runiformint|rnormal|rbinomial|rpoisson|rbeta|rgamma|rchi2|rexponential|rlogistic|rt|rhypergeometric|rnbinomial|rweibull)\("
        generate byte draw = regexm(`L', "`cmds'") | regexm(`L', "`fns'") | ///
            regexm(`L', "(vce\((bootstrap|jackknife)|bayes[ `T']*:)")
        generate byte pyrandom = regexm(`L', "(np\.random|default_rng|random\.seed|torch\.manual_seed|random\.random)")
        generate byte sortns = regexm(`L', "^[ `T']*(quietly[ `T']+)?sort[ `T']") & !regexm(`L', "stable")
        keep if seed != "" | rng != "" | ver != "" | reps != "" | draw | pyrandom | sortns
    }
    local nseed 0
    local seeds ""
    local rngs ""
    local vers ""
    local reps ""
    local ndraw 0
    local nsort 0
    local npy 0
    local firstdraw .
    local firstseed .
    forvalues i = 1/`=_N' {
        local ln = lineno[`i']
        if seed[`i'] != "" {
            local ++nseed
            if `firstseed' == . local firstseed = stmt[`i']
        }
        if rng[`i'] != ""  local rngs "`rngs' `=rng[`i']'"
        if ver[`i'] != ""  local vers "`vers' `=ver[`i']'"
        if reps[`i'] != "" local reps "`reps' `=reps[`i']'"
        if draw[`i'] {
            local ++ndraw
            if `firstdraw' == . local firstdraw `ln'
        }
        local nsort = `nsort' + sortns[`i']
        local npy = `npy' + pyrandom[`i']
    }
    * seeds are kept as written: a seed given by a macro (set seed `s')
    * stays macro text, so it goes through Mata and macval(), never expanded
    mata: _driftcheck_seedlist("seed", "seeds")
    local rngs = strtrim("`rngs'")
    local vers = strtrim("`vers'")
    local reps = strtrim("`reps'")
    mata: st_local("dbase", pathbasename(st_local("dofile")))
    display as text `"Do-file: {res}`dbase'{txt} (`=substr("`hash'", 1, 16)'...)"'
    display as text "  set seed:           " as result cond(`"`macval(seeds)'"' == "", "none", `"`macval(seeds)'"')
    display as text "  set rng:            " as result cond("`rngs'" == "", "not set (Stata's default for the version in force)", "`rngs'")
    display as text "  version statements: " as result cond("`vers'" == "", "none", "`vers'")
    display as text "  random draws:       " as result `ndraw' as text " lines" ///
        as text cond(`ndraw', ", first on line `firstdraw'", "")
    display as text "  reps():             " as result cond("`reps'" == "", "none", "`reps'")
    display as text "  sort without stable:" as result %3.0f `nsort' as text " lines (ties can reorder rows between runs)"
    local nwarn 0
    if `ndraw' & `nseed' == 0 {
        display as text "  warning: the do-file draws random numbers but never sets a seed"
        local ++nwarn
    }
    if `ndraw' & `nseed' & `firstdraw' < `firstseed' {
        display as text "  warning: the first random draw (line `firstdraw') comes before"
        display as text "  the first set seed (line `firstseed')"
        local ++nwarn
    }
    if "`vers'" != "" & "`rngs'" == "" & `ndraw' {
        foreach v of local vers {
            if real("`v'") < 14 {
                display as text "  warning: under version `v', set seed selects the older KISS generator"
                display as text "  unless the do-file also gives set rng"
                local ++nwarn
            }
        }
    }
    if `npy' display as text "  note: Python random-number calls found on " as result `npy' as text " lines; their seeds are not checked here"
    restore

    local fail 0
    if "`freeze'" != "" {
        preserve
        quietly {
            clear
            set obs 1
            generate str2045 seeds = `"`macval(seeds)'"'
            generate str244 rng = "`rngs'"
            generate str244 versions = "`vers'"
            generate str244 reps = "`reps'"
            generate long draws = `ndraw'
            generate str128 hash = "`hash'"
        }
        _driftcheck_freeze using `"`freeze'"', note(`"code check of `dbase'"') `replace'
        restore
    }
    if "`compare'" != "" {
        preserve
        _driftcheck_load `"`compare'"' "brief"
        local changed = r(changed)
        local signed = r(signed)
        local base `"`r(base)'"'
        capture noisily _driftcheck_refcheck `changed' `signed' "`allowunsigned'"
        if _rc {
            local rc = _rc
            restore
            exit `rc'
        }
        local s_ref = seeds[1]
        local g_ref = rng[1]
        local v_ref = versions[1]
        local r_ref = reps[1]
        local h_ref = hash[1]
        restore
        if "`h_ref'" != "`hash'" display as text "  the do-file's text changed since the reference was frozen"
        else display as text "  the do-file's text is unchanged since the reference was frozen"
        foreach x in s g v r {
            * the same text has the same seeds; a reference from an earlier
            * version of driftcheck may list fewer of them
            if "`h_ref'" == "`hash'" continue
            local cur = cond("`x'" == "s", `"`macval(seeds)'"', cond("`x'" == "g", "`rngs'", cond("`x'" == "v", "`vers'", "`reps'")))
            local lab = cond("`x'" == "s", "set seed", cond("`x'" == "g", "set rng", cond("`x'" == "v", "version", "reps()")))
            if `"`macval(`x'_ref)'"' != `"`macval(cur)'"' {
                display as text "  " as result "`lab'" as text " changed: " as result cond(`"`macval(`x'_ref)'"' == "", "none", `"`macval(`x'_ref)'"') ///
                    as text " in the reference, " as result cond(`"`macval(cur)'"' == "", "none", `"`macval(cur)'"') as text " now"
                if inlist("`x'", "s", "g") local fail 1
                else local ++nwarn
            }
        }
    }
    if `ndraw' & `nseed' == 0 local fail 1
    return local seeds `"`macval(seeds)'"'
    return local rng "`rngs'"
    return local versions "`vers'"
    return local reps "`reps'"
    return local hash "`hash'"
    return scalar draws = `ndraw'
    return scalar warnings = `nwarn'
    local st = cond(`fail', "stop", cond(`nwarn', "warn", "pass"))
    if `"`log'"' != "" {
        _driftcheck_ledger `"`log'"' "code" `"`dbase'"' "" "" `ndraw' `"seeds=`macval(seeds)'"' "`st'" "rng=`rngs' version=`vers' reps=`reps'"
    }
    if `fail' {
        if "`stop'" == "" {
            display as error "driftcheck stops: the do-file's random-number settings are missing or changed"
            exit 9
        }
        display as text "the random-number settings are missing or changed; not stopping (nostop)"
    }
end

* ===========================================================================
* driftcheck file: a downloaded or saved file against its frozen checksum
* ===========================================================================
program define _driftcheck_file, rclass
    version 16.0
    syntax anything(name=fname) [, FREEZE(string) CHECK(string) MINsize(real 0) REPLACE ///
        ALLOWchange noSTOP ALLOWUNSigned LOG(string)]
    mata: _driftcheck_names(("fname", "freeze", "check", "log"))
    _driftcheck_badname `badname'
    local fname `fname'
    capture confirm file `"`fname'"'
    if _rc {
        display as error `"file not found: `fname'"'
        exit 601
    }
    _driftcheck_outputs `"`log'"' `"`freeze'"' `"`fname'"'
    _driftcheck_tworefs `"`freeze'"' `"`check'"' check
    quietly checksum `"`fname'"'
    local size = r(filelen)
    local crc = r(checksum)
    _driftcheck_hash file `"`fname'"'
    local hash `"`r(hash)'"'
    local method `"`r(method)'"'
    * read the first line and look for the signs of an error page
    mata: _driftcheck_firstline(st_local("fname"), 0)
    mata: st_local("fbase", pathbasename(st_local("fname")))
    display as text `"File: {res}`fbase'{txt}, "' as result `size' as text " bytes, " ///
        as result "`method'" as text " " as result substr("`hash'", 1, 16) as text "..."
    local fail 0
    if `bad' {
        display as text "  warning: the file starts like a web page or an error message, not data:"
        mata: _driftcheck_firstline(st_local("fname"), 1)
        local fail 1
    }
    if `size' < `minsize' {
        display as text "  warning: the file is smaller than minsize(`minsize') bytes"
        local fail 1
    }
    if "`freeze'" != "" {
        if `fail' {
            display as error "driftcheck will not freeze a file that looks like an error page or is too small"
            exit 9
        }
        preserve
        quietly {
            clear
            set obs 1
            generate str244 file = `"`fbase'"'
            generate double bytes = `size'
            generate double crc = `crc'
            generate str128 hash = "`hash'"
            generate str8 method = "`method'"
        }
        _driftcheck_freeze using `"`freeze'"', note(`"checksum of `fbase'"') `replace'
        restore
    }
    if "`check'" != "" {
        preserve
        _driftcheck_load `"`check'"' "brief"
        local changed = r(changed)
        local signed = r(signed)
        capture noisily _driftcheck_refcheck `changed' `signed' "`allowunsigned'"
        if _rc {
            local rc = _rc
            restore
            exit `rc'
        }
        local h_ref = hash[1]
        local m_ref = method[1]
        local b_ref = bytes[1]
        local c_ref = crc[1]
        restore
        local same = "`h_ref'" == "`hash'"
        if `same' display as text "  matches the frozen checksum"
        else {
            display as text "  differs from the frozen checksum (" as result `b_ref' as text " bytes then, " ///
                as result `size' as text " now)"
            if "`allowchange'" == "" local fail 1
        }
        return scalar same = `same'
    }
    return scalar bytes = `size'
    return local hash "`hash'"
    return local method "`method'"
    local st = cond(`fail', "stop", "pass")
    if `"`log'"' != "" {
        _driftcheck_ledger `"`log'"' "file" `"`fbase'"' "" "" `size' "hash=`=substr("`hash'", 1, 16)'" "`st'" "`method'"
    }
    if `fail' {
        if "`stop'" == "" {
            display as error "driftcheck stops: the file is not the one that was frozen, or it is not data"
            exit 9
        }
        display as text "the file failed its check; not stopping (nostop)"
    }
end

* ===========================================================================
* driftcheck invariance: one answer per item across rewordings of the prompt
* ===========================================================================
program define _driftcheck_invariance, rclass
    version 16.0
    syntax varname , ID(varlist) VARiant(varname) MINagree(real) [LIST(integer 10) LEVel(cilevel) noSTOP LOG(string)]
    mata: _driftcheck_names("log")
    _driftcheck_badname `badname'
    if `minagree' < 0 | `minagree' > 1 {
        display as error "minagree() must be between 0 and 1"
        exit 198
    }
    local var `varlist'
    _driftcheck_outputs `"`log'"'
    capture isid `id' `variant'
    if _rc {
        display as error "id() and variant() do not identify the rows uniquely"
        exit 459
    }
    preserve
    tempvar nv nd first
    quietly bysort `id' (`variant'): generate long `nv' = _N
    quietly by `id' `var', sort: generate byte `first' = _n == 1
    quietly by `id': egen long `nd' = total(`first')
    quietly by `id': keep if _n == 1
    local N = _N
    quietly count if `nd' == 1
    local ncons = r(N)
    quietly summarize `nv', meanonly
    local vmin = r(min)
    local vmax = r(max)
    local share = `ncons' / `N'
    _driftcheck_ci `N' `ncons' `level'
    display as text "Items: " as result `N' as text ", wordings per item: " as result `vmin' ///
        cond(`vmin' != `vmax', "-`vmax'", "")
    display as text "  same answer under every wording: " as result `ncons' as text " (" ///
        as result strtrim(string(100*`share', "%5.1f")) as text "%; CI " as result ///
        strtrim(string(100*r(wlb), "%5.1f")) as text " to " as result strtrim(string(100*r(wub), "%5.1f")) as text "%)"
    if `ncons' < `N' & `list' > 0 {
        display as text "  items whose answer depends on the wording (first `list'):"
        local shown 0
        forvalues i = 1/`=_N' {
            if `shown' < `list' & `nd'[`i'] > 1 {
                _driftcheck_idtext `i' "`id'"
                display as text "    `id' " r(text) ": " as result `nd'[`i'] as text " different answers"
                local ++shown
            }
        }
    }
    restore
    return scalar N = `N'
    return scalar consistent = `ncons'
    return scalar share = `share'
    local st = cond(`share' < `minagree', "stop", "pass")
    if `"`log'"' != "" {
        _driftcheck_ledger `"`log'"' "invariance `var'" "" "" "" `N' "share=`=strofreal(`share', "%6.4f")'" "`st'" ""
    }
    if `share' < `minagree' {
        if "`stop'" == "" {
            display as error "driftcheck stops: the answers depend on the wording of the prompt"
            exit 9
        }
        display as text "the answers depend on the wording; not stopping (nostop)"
    }
end

* ===========================================================================
* driftcheck power: how many reference rows a check needs
* ===========================================================================
program define _driftcheck_power, rclass
    version 16.0
    syntax [, N(numlist integer >0) P0(real 0.95) DROP(real 0.10) ALPha(real 0.05) POWer(real 0.80) MAXn(integer 2000)]
    if "`n'" == "" local n 10 20 30 50 100 200
    if `p0' <= 0 | `p0' > 1 | `drop' <= 0 | `drop' >= `p0' {
        display as error "p0() must be in (0, 1] and drop() between 0 and p0()"
        exit 198
    }
    if `alpha' <= 0 | `alpha' >= 0.5 {
        display as error "alpha() must be between 0 and 0.5"
        exit 198
    }
    if `power' <= 0 | `power' >= 1 {
        display as error "power() must be between 0 and 1"
        exit 198
    }
    display as text "If every row agrees, change rates up to these cannot be ruled out"
    display as text "(one-sided " as result "`=100*(1-`alpha')'" as text "% exact bound):"
    display as text "  " %8s "rows" %14s "up to"
    foreach k of local n {
        display as text "  " as result %8.0f `k' %13.1f 100 * (1 - `alpha'^(1/`k')) as text "%"
    }
    local p1 = `p0' - `drop'
    local found .
    local pw .
    forvalues k = 5/`maxn' {
        * largest number of agreeing rows that is significantly low under p0
        local crit = -1
        forvalues x = 0/`k' {
            local cdf = cond(`x' == `k', 1, 1 - binomialtail(`k', `x' + 1, `p0'))
            if `cdf' <= `alpha' local crit `x'
            else continue, break
        }
        if `crit' >= 0 {
            local pw = 1 - binomialtail(`k', `crit' + 1, `p1')
            if `pw' >= `power' {
                local found `k'
                continue, break
            }
        }
    }
    display as text _n "Rows needed to detect a fall in agreement from " as result %4.2f `p0' as text " to " ///
        as result %4.2f `p1' as text ","
    display as text "with a one-sided exact test at alpha " as result %4.2f `alpha' as text ":"
    if `found' < . {
        display as text "  " as result `found' as text " rows give power " as result %5.3f `pw'
        display as text "  (exact tests move in steps, so power can dip slightly at some larger n)"
    }
    else display as text "  more than `maxn' rows"
    return scalar n = `found'
    return scalar power = `pw'
end

* ===========================================================================
* driftcheck verifylog: recompute the hash chain of a driftcheck log
* ===========================================================================
program define _driftcheck_verifylog, rclass
    version 16.0
    syntax using/
    capture confirm file `"`using'"'
    if _rc {
        display as error `"log not found: `using'"'
        exit 601
    }
    tempname fh
    file open `fh' using `"`using'"', read text
    local prev "start"
    local n 0
    local bad 0
    file read `fh' line
    while r(eof) == 0 {
        if substr(`"`macval(line)'"', 1, 1) != "#" & `"`macval(line)'"' != "" {
            local ++n
            mata: _driftcheck_splitlast(st_local("line"))
            if `"`macval(prevfield)'"' != `"`prev'"' & !`bad' local bad `n'
            _driftcheck_hash text `"`macval(body)'"'
            if `"`r(hash)'"' != `"`hashfield'"' & !`bad' local bad `n'
            local prev `"`hashfield'"'
        }
        file read `fh' line
    }
    file close `fh'
    return scalar N = `n'
    return scalar broken = `bad'
    if `bad' {
        display as error "driftcheck stops: the log was edited; the chain breaks at entry `bad' of `n'"
        exit 9
    }
    display as text "Log: " as result `n' as text " entries, chain intact"
end

* ===========================================================================
* driftcheck scorecard (the default): every check that applies, one table
* ===========================================================================
program define _driftcheck_scorecard, rclass
    version 16.0
    syntax varname using/ , ID(varlist) [VALues MINagree(real -1) ALPha(real 0.05) LEVel(cilevel) ///
        TOLerance(real 1e-6) DIGits(integer -1) GOLD(name) HOLDout(name) CANary(name) GAP(real 0.10) ///
        MARGin(name) PROB(name) LLM(string) FINGERprint(string) TEMPerature(string) SEED(string) ///
        PROMPT(string) ALLOWUNSigned SAVing(string asis) noSTOP LOG(string)]
    mata: _driftcheck_names(("using", "saving", "log"))
    _driftcheck_badname `badname'
    local var `varlist'
    _driftcheck_outputs `"`log'"' `"`saving'"' `"`using'"' `"`prompt'"'
    local isstr = substr("`: type `var''", 1, 3) == "str"
    local mode = cond("`values'" != "" & !`isstr', "values", "labels")

    * the reference: provenance and the settings stored at freeze
    preserve
    quietly _driftcheck_load `"`using'"' "none"
    local changed = r(changed)
    local signed = r(signed)
    foreach c in llm fingerprint temperature seed prompt band_p band_R base frozen {
        local r_`c' `"`r(`c')'"'
    }
    restore

    tempname post
    tempfile rows
    postfile `post' int order str40 check str80 result str8 status using `"`rows'"'
    local o 0
    local nstop 0
    local nwarn 0
    * an edited or unsigned reference stops the run even with nostop
    local refstop 0

    * reference integrity
    if `changed' {
        post `post' (`++o') ("Reference file") ("edited after it was frozen") ("stop")
        local ++nstop
        local refstop 1
    }
    else if !`signed' {
        local st = cond("`allowunsigned'" == "", "stop", "warn")
        post `post' (`++o') ("Reference file") ("no data signature; edits cannot be detected") ("`st'")
        if "`st'" == "stop" {
            local ++nstop
            local refstop 1
        }
        else local ++nwarn
    }
    else post `post' (`++o') ("Reference file") ("unchanged since `r_frozen'") ("pass")

    local meta llm(`"`llm'"') fingerprint(`"`fingerprint'"') temperature(`"`temperature'"') ///
        seed(`"`seed'"') prompt(`"`prompt'"')
    if !`changed' & (`signed' | "`allowunsigned'" != "") {
        if "`mode'" == "labels" {
            if `minagree' == -1 & "`r_band_p'" == "" {
                display as error "set minagree(), or freeze the reference with replicates()"
                exit 198
            }
            local mopt = cond(`minagree' == -1, "", "minagree(`minagree')")
            foreach o2 in gold holdout canary margin prob {
                if "``o2''" != "" local mopt `mopt' `o2'(``o2'')
            }
            quietly _driftcheck_labels `var' using `"`using'"', id(`id') `mopt' alpha(`alpha') ///
                level(`level') gap(`gap') list(0) nostop allowunsigned
            local N = r(N)
            local same = r(same)
            local agree = r(agree)
            local lb = r(agree_lb)
            local ub = r(agree_ub)
            local diffub = r(diff_ub)
            local kappa = r(kappa)
            local ac1 = r(ac1)
            local psm = r(p_sm)
            local chg = r(changed)
            local lscal : r(scalars)
            foreach x in p_low p_high gold_now gold_ref agree_holdout agree_working canary_failed margin_p brier_now brier_ref {
                capture local `x' = r(`x')
                if "``x''" == "" local `x' .
            }
            local res = "`same' of `N' same (" + strofreal(100*`agree', "%5.1f") + "%; CI " + ///
                strofreal(100*`lb', "%5.1f") + " to " + strofreal(100*`ub', "%5.1f") + "%)"
            if `minagree' != -1 {
                local st = cond(`agree' < `minagree', "stop", "pass")
                post `post' (`++o') ("Agreement") ("`res'; minimum " + strofreal(`minagree', "%5.3f")) ("`st'")
            }
            else post `post' (`++o') ("Agreement") ("`res'") ("info")
            if "`st'" == "stop" & `minagree' != -1 local ++nstop
            if `p_low' < . {
                local st = cond(`p_low' < `alpha', "stop", "pass")
                post `post' (`++o') ("Below replicate runs?") ("p = " + strofreal(`p_low', "%6.4f") + " against `r_band_R' runs, mean " + strofreal(`r_band_p', "%5.3f")) ("`st'")
                if "`st'" == "stop" local ++nstop
                local st = cond(`p_high' < `alpha' & `r_band_p' < 1, "warn", "pass")
                post `post' (`++o') ("Too stable (cache)?") ("p = " + strofreal(`p_high', "%6.4f")) ("`st'")
                if "`st'" == "warn" local ++nwarn
            }
            else {
                post `post' (`++o') ("Below replicate runs?") ("not checked; freeze with answer() and replicates()") ("-")
                post `post' (`++o') ("Too stable (cache)?") ("not checked; needs replicates()") ("-")
            }
            post `post' (`++o') ("Kappa and AC1") ("kappa " + strofreal(`kappa', "%5.3f") + ", AC1 " + strofreal(`ac1', "%5.3f")) ("info")
            if `chg' & `psm' < . {
                local st = cond(`psm' < `alpha', "warn", "pass")
                post `post' (`++o') ("Changes lean one way?") ("Stuart-Maxwell p = " + strofreal(`psm', "%5.3f")) ("`st'")
                if "`st'" == "warn" local ++nwarn
            }
            else post `post' (`++o') ("Changes lean one way?") (cond(`chg', "too few categories to test", "no changed answers")) ("pass")
            post `post' (`++o') ("Change rate, upper bound") (strofreal(100*`diffub', "%5.1f") + "% (one-sided exact bound)") ("info")
            if `gold_now' < . {
                local st = cond(`gold_ref' - `gold_now' > `gap', "warn", "pass")
                post `post' (`++o') ("Accuracy on gold answers") ("now " + strofreal(`gold_now', "%5.3f") + ", reference " + strofreal(`gold_ref', "%5.3f")) ("`st'")
                if "`st'" == "warn" local ++nwarn
            }
            else post `post' (`++o') ("Accuracy on gold answers") (cond("`gold'" == "", "not checked; add gold()", "not checked; no rows with a gold answer")) ("-")
            if `agree_holdout' < . {
                local st = cond(`agree_working' - `agree_holdout' > `gap', "warn", "pass")
                post `post' (`++o') ("Sealed holdout") ("holdout " + strofreal(`agree_holdout', "%5.3f") + ", other rows " + strofreal(`agree_working', "%5.3f")) ("`st'")
                if "`st'" == "warn" local ++nwarn
            }
            else post `post' (`++o') ("Sealed holdout") (cond("`holdout'" == "", "not checked; add holdout()", "not checked; needs holdout rows and other rows")) ("-")
            if `canary_failed' < . {
                local st = cond(`canary_failed' > 0, "warn", "pass")
                post `post' (`++o') ("Canary rows") ("`canary_failed' failed") ("`st'")
                if "`st'" == "warn" local ++nwarn
            }
            else post `post' (`++o') ("Canary rows") (cond("`canary'" == "", "not checked; add canary()", "not checked; no canary rows")) ("-")
            if `margin_p' < . {
                local st = cond(`margin_p' < `alpha', "warn", "pass")
                post `post' (`++o') ("Less sure of same answers?") ("signed-rank p = " + strofreal(`margin_p', "%5.3f")) ("`st'")
                if "`st'" == "warn" local ++nwarn
            }
            else if `: list posof "margin_p" in lscal' {
                * the test ran, but every margin on the same answers is unchanged
                post `post' (`++o') ("Less sure of same answers?") ("margins unchanged") ("pass")
            }
            else post `post' (`++o') ("Less sure of same answers?") (cond("`margin'" == "", "not checked; add margin()", "not checked; needs more than 5 same answers")) ("-")
            if `brier_now' < . {
                local st = cond(`brier_now' > `brier_ref' + 0.05, "warn", "pass")
                post `post' (`++o') ("Calibration (Brier)") ("now " + strofreal(`brier_now', "%6.4f") + ", reference " + strofreal(`brier_ref', "%6.4f")) ("`st'")
                if "`st'" == "warn" local ++nwarn
            }
            else post `post' (`++o') ("Calibration (Brier)") (cond("`prob'" != "" & "`gold'" != "", "not checked; no rows with a gold answer", "not checked; add prob() and gold()")) ("-")
        }
        else {
            local dopt = cond(`digits' >= 0, "digits(`digits')", "")
            quietly _driftcheck_values `var' using `"`using'"', id(`id') tolerance(`tolerance') `dopt' ///
                alpha(`alpha') list(0) nostop allowunsigned
            local N = r(N)
            local nf = r(outside) + r(missing)
            local maxd = r(maxdiff)
            foreach x in p_heap p_lastdigit p_benford heap_now heap_ref p_lastdigit_ref p_benford_ref {
                capture local `x' = r(`x')
                if "``x''" == "" local `x' .
            }
            local st = cond(`nf', "stop", "pass")
            post `post' (`++o') ("Values within tolerance") ("`=`N'-`nf'' of `N'; largest difference " + strofreal(`maxd', "%10.0g")) ("`st'")
            if "`st'" == "stop" local ++nstop
            foreach x in heap lastdigit benford {
                local lab = cond("`x'" == "heap", "More values end in 0 or 5?", cond("`x'" == "lastdigit", "Final digits even?", "First digits fit Benford?"))
                if `p_`x'' < . {
                    * the rule of driftcheck values: more values end in 0 or 5 now, or
                    * the digits depart now and did not in the reference
                    if "`x'" == "heap" local dep = `heap_now' > `heap_ref'
                    else local dep = `p_`x'_ref' >= `alpha'
                    local st = cond(`p_`x'' < `alpha' & `dep', "warn", "pass")
                    post `post' (`++o') ("`lab'") ("p = " + strofreal(`p_`x'', "%5.3f")) ("`st'")
                    if "`st'" == "warn" local ++nwarn
                }
                else {
                    local why = cond(`digits' < 0, "add digits()", cond("`x'" == "heap", "no values to compare", cond("`x'" == "lastdigit", "needs 30 or more values", "needs 50 or more positive values spanning 100-fold")))
                    post `post' (`++o') ("`lab'") ("not checked; `why'") ("-")
                }
            }
        }
        * instrument settings
        local diffs ""
        if `"`prompt'"' != "" {
            _driftcheck_prompthash `"`prompt'"'
            local prompt `"`r(hash)'"'
        }
        local given 0
        local compared 0
        foreach c in llm fingerprint temperature seed prompt {
            if `"``c''"' != "" local ++given
            if `"``c''"' != "" & `"`r_`c''"' != "" local ++compared
            if `"``c''"' != "" & `"`r_`c''"' != "" & `"``c''"' != `"`r_`c''"' local diffs "`diffs' `c'"
        }
        local diffs = strtrim("`diffs'")
        if `given' == 0 post `post' (`++o') ("LLM settings") ("not checked; add llm(), prompt()") ("-")
        else if `compared' == 0 post `post' (`++o') ("LLM settings") ("not checked; none stored at freeze") ("-")
        else if "`diffs'" == "" post `post' (`++o') ("LLM settings") ("same as at freeze") ("pass")
        else {
            post `post' (`++o') ("LLM settings") ("changed: `diffs'") ("warn")
            local ++nwarn
        }
    }
    postclose `post'

    preserve
    quietly use `"`rows'"', clear
    display as text _n "driftcheck scorecard: " as result "`var'" as text " against " as result `"`r_base'"' ///
        as text " (" as result "`mode'" as text ")"
    display as text "{hline 30}{c TT}{hline 39}{c TT}{hline 8}"
    display as text " " %-28s "Check" " {c |} " %-37s "Result" " {c |} Status"
    display as text "{hline 30}{c +}{hline 39}{c +}{hline 8}"
    forvalues i = 1/`=_N' {
        local sc = cond(status[`i'] == "stop", "error", cond(status[`i'] == "warn", "result", "text"))
        local rest = result[`i']
        local first 1
        while `"`rest'"' != "" {
            * take as many words as fit in 37 columns
            local piece ""
            gettoken w rest2 : rest, parse(" ")
            while `"`w'"' != "" & strlen(strtrim(`"`piece' `w'"')) <= 37 {
                local piece = strtrim(`"`piece' `w'"')
                local rest `"`rest2'"'
                gettoken w rest2 : rest, parse(" ")
            }
            if `"`piece'"' == "" {
                local piece = substr(`"`rest'"', 1, 37)
                local rest = substr(`"`rest'"', 38, .)
            }
            local rest = strtrim(`"`rest'"')
            if `first' display as text " " %-28s check[`i'] " {c |} " %-37s `"`piece'"' " {c |} " as `sc' status[`i']
            else       display as text " " %-28s "" " {c |} " %-37s `"`piece'"' " {c |}"
            local first 0
        }
    }
    display as text "{hline 30}{c BT}{hline 39}{c BT}{hline 8}"
    display as text "stop: " as result `nstop' as text "   warn: " as result `nwarn' ///
        as text "   (- marks a check that needs an option; see {help driftcheck##scorecard:help driftcheck})"
    if `"`saving'"' != "" {
        gettoken sfile sopts : saving, parse(",")
        local sopts = subinstr(`"`sopts'"', ",", "", 1)
        mata: st_local("ssfx", pathsuffix(st_local("sfile")))
        drop order
        if "`ssfx'" == ".xlsx" | "`ssfx'" == ".xls" quietly export excel using `"`sfile'"', firstrow(variables) `sopts'
        else if "`ssfx'" == ".csv" quietly export delimited using `"`sfile'"', `sopts'
        else quietly save `"`sfile'"', `sopts'
        display as text `"Scorecard saved to {res}`sfile'"'
    }
    restore
    return scalar stops = `nstop'
    return scalar warnings = `nwarn'
    local st = cond(`nstop', "stop", cond(`nwarn', "warn", "pass"))
    if `"`log'"' != "" {
        _driftcheck_ledger `"`log'"' "scorecard `var'" `"`r_base'"' `"`llm'"' `"`fingerprint'"' . "stops=`nstop'" "`st'" "warnings=`nwarn'"
    }
    if `nstop' & ("`stop'" == "" | `refstop') {
        display as error "driftcheck stops: `nstop' check(s) failed; driftcheck `mode' shows the rows"
        exit 9
    }
end

mata:
real scalar _driftcheck_cond(real matrix V)
{
    real colvector ev, keep
    real scalar lo
    if (rows(V) == 0) return(.)
    // terms with zero variance (base levels, omitted terms) carry no
    // information; their zero eigenvalues come back as round-off
    keep = selectindex(diagonal(V) :> 0)
    if (rows(keep) == 0) return(.)
    ev = symeigenvalues(V[keep, keep])'
    ev = select(ev, ev :> 0)
    if (rows(ev) == 0) return(.)
    lo = min(ev)
    return(max(ev) / lo)
}

void _driftcheck_readlines(string scalar fn)
{
    string colvector L
    real scalar v
    L = cat(fn)
    st_addobs(rows(L))
    v = st_addvar("strL", "line")
    if (rows(L)) st_sstore(., v, L)
}

// blank out block comments (slash-star to star-slash) in a string variable,
// across lines and nested as Stata allows; a // comment or a whole-line *
// comment hides a block opener that follows it
void _driftcheck_unblock(string scalar var)
{
    string colvector L
    string scalar s, out
    string scalar op, cl
    real scalar i, d, p, q, c
    op = "/" + "*"
    cl = "*" + "/"
    L = st_sdata(., var)
    d = 0
    for (i = 1; i <= rows(L); i++) {
        s = L[i]
        out = ""
        if (d == 0 & regexm(s, "^[ " + char(9) + "]*\*")) continue
        while (s != "") {
            p = strpos(s, op)
            if (d == 0) {
                c = regexm(s, "(^|[ " + char(9) + "])//") ? strpos(s, regexs(0)) : 0
                if (p == 0 | (c > 0 & c < p)) {
                    out = out + s
                    s = ""
                }
                else {
                    out = out + substr(s, 1, p - 1) + " "
                    s = substr(s, p + 2, .)
                    d = 1
                }
            }
            else {
                q = strpos(s, cl)
                if (p == 0 & q == 0) s = ""
                else if (p > 0 & (q == 0 | p < q)) {
                    d++
                    s = substr(s, p + 2, .)
                }
                else {
                    d--
                    s = substr(s, q + 2, .)
                }
            }
        }
        L[i] = out
    }
    st_sstore(., var, L)
}

// the non-empty values of a string variable, space separated, into a local
// macro, with no macro expansion on the way
void _driftcheck_seedlist(string scalar var, string scalar mac)
{
    string colvector S
    real scalar i
    string scalar out
    S = st_sdata(., var)
    out = ""
    for (i = 1; i <= rows(S); i++) {
        if (S[i] != "") out = out + (out == "" ? "" : " ") + S[i]
    }
    st_local(mac, out)
}

void _driftcheck_splitlast(string scalar line)
{
    string scalar b
    real scalar p
    p = strrpos(line, char(9))
    if (p == 0) {
        st_local("hashfield", "")
        st_local("prevfield", "")
        st_local("body", line)
        return
    }
    b = substr(line, 1, p - 1)
    st_local("hashfield", substr(line, p + 1, .))
    st_local("prevfield", substr(b, strrpos(b, char(9)) + 1, .))
    st_local("body", b)
}

// the start of a file's first line: sets local bad when it has the signs of an
// error page, or prints it; read as bytes, so any file and any length works
void _driftcheck_firstline(string scalar fn, real scalar show)
{
    real scalar fh, i, bad
    string matrix x
    string scalar s, h
    string rowvector signs
    fh = fopen(fn, "r")
    x = fread(fh, 4096)
    fclose(fh)
    s = (x == J(0, 0, "") ? "" : x)
    if (strpos(s, char(10))) s = substr(s, 1, strpos(s, char(10)) - 1)
    if (show) {
        display("  " + subinstr(substr(s, 1, 70), char(13), ""), 1)
        return
    }
    signs = ("<!doctype", "<html", "access denied", "error 404", "404 not found",
        "403 forbidden", "too many requests", "rate limit", "<?xml")
    h = strlower(substr(s, 1, 300))
    bad = 0
    for (i = 1; i <= cols(signs); i++) if (strpos(h, signs[i])) bad = 1
    st_local("bad", strofreal(bad))
}

// do two names point to the same file?  (the case of letters is ignored)
real scalar _driftcheck_samefile(string scalar a, string scalar b)
{
    string scalar t, q, e
    if (_driftcheck_fullname(a) == _driftcheck_fullname(b)) return(1)
    if (st_global("c(os)") == "Windows" | !fileexists(_driftcheck_long(a)) | !fileexists(_driftcheck_long(b))) return(0)
    t = st_tempfilename()
    q = char(39)
    e = q + char(92) + q + q
    st_local("_dc_cmd", "[ " + q + subinstr(_driftcheck_long(a), q, e) + q + " -ef " + q + subinstr(_driftcheck_long(b), q, e) + q + " ] && echo 1 > " + q + t + q)
    stata("quietly shell " + char(96) + "macval(_dc_cmd)" + char(39), 1)
    return(fileexists(t))
}

// the name with the home folder for a leading ~/ and .dta when it has no suffix
string scalar _driftcheck_long(string scalar f)
{
    string scalar s
    s = f
    if (substr(f, 1, 2) == "~/") {
        stata("local _dc_home : env HOME", 1)
        s = st_local("_dc_home") + substr(f, 2, .)
    }
    return(pathsuffix(s) == "" ? s + ".dta" : s)
}

// sets local badname to the first of the locals n whose text Stata reads in
// part as a macro: a file name with such a part would lead to another file
void _driftcheck_names(string rowvector n)
{
    real scalar i
    st_local("badname", "")
    for (i = cols(n); i >= 1; i--) {
        if (_stata("local _dc_v " + char(96) + char(34) + char(96) + n[i] + char(39) + char(34) + char(39), 1)) st_local("badname", n[i])
        else if (st_local("_dc_v") != st_local(n[i])) st_local("badname", n[i])
    }
}

// a full file name in lower case, with / and .dta added; the folder is the one
// the system opens, so a link to a folder and the folder give one name
string scalar _driftcheck_fullname(string scalar f)
{
    string rowvector T, K
    string scalar s, dir, base, here
    real scalar i
    s = _driftcheck_long(f)
    s = pathisabs(s) ? s : pathjoin(pwd(), s)
    dir = base = ""
    pathsplit(s, dir, base)
    here = pwd()
    // the last / matters: without it, _chdir() leaves out a .. at the end
    if (_chdir(dir + "/") == 0) {
        s = pathjoin(pwd(), base)
        (void) _chdir(here)
    }
    T = tokens(subinstr(s, char(92), "/"), "/")
    K = J(1, 0, "")
    for (i = 1; i <= cols(T); i++) {
        if (T[i] == "/" | T[i] == ".") continue
        if (T[i] == "..") K = cols(K) > 1 ? K[1..cols(K) - 1] : J(1, 0, "")
        else K = K, T[i]
    }
    return(ustrlower(ustrnormalize(invtokens(K, "/"), "nfc")))
}
end
