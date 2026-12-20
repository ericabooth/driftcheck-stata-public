* ==============================================================================
* driftcheck_examples.do: applied examples for driftcheck
*
* Purpose.  Nine short scenarios, each one a way an LLM enters an applied
* project: coding case notes, pulling numbers from a published report,
* looking up figures in an agency file, writing estimation code, editing a
* do-file, downloading a file, building survey weights, and the choice of a
* stop rule and of how many test items to keep.  Each scenario is
* self-contained and starts with a comment block that gives the situation,
* what goes in the reference, and what to look at in the output.
*
* The reference.  In every scenario the reference is a Stata dataset of test
* items with answers a person verified, saved once with driftcheck freeze
* and then left unchanged.  The check tests that the LLM still gives the
* verified answers; it does not judge whether an answer is true.
*
* Stops.  A driftcheck check that fails stops the do-file with r(9).  Where a
* stop is the point of a scenario, the command runs under capture noisily so
* that the walk-through continues; the comment says so.  In a real project,
* leave out capture so the do-file stops.
*
* How to run.  After installing the package,
*     net get driftcheck, from("https://raw.githubusercontent.com/ericabooth/driftcheck-stata-public/main/")
*     do driftcheck_examples.do
* or, from a clone of the repository, cd to the clone and type
*     do driftcheck_examples.do
* The do-file finds driftcheck_key.csv, driftcheck_rerun.csv, and
* driftcheck_published.csv in the current folder or on the adopath, copies
* them to a new folder under c(tmpdir), and writes all of its files there.
* It writes nothing to the current folder and returns to it at the end.
* Requires Stata 16 or newer with Python set up, as driftcheck does.
*
* Author: Eric A. Booth, Sr Researcher, Texas 2036
* ==============================================================================

version 16.0
set more off

* --- find the example files and set up a scratch folder ----------------------
local home `"`c(pwd)'"'
local exfiles driftcheck_key.csv driftcheck_rerun.csv driftcheck_published.csv
local k 0
foreach f of local exfiles {
    local ++k
    capture confirm file `"`home'/`f'"'
    if !_rc local src`k' `"`home'/`f'"'
    else {
        capture findfile `f'
        if _rc {
            display as error "`f' not found in the current folder or on the adopath;"
            display as error "type net get driftcheck, or cd to a clone of the repository"
            exit 601
        }
        local src`k' `"`r(fn)'"'
    }
}
tempfile tf
local work `"`tf'_dcex"'
mkdir `"`work'"'
quietly cd `"`work'"'
local k 0
foreach f of local exfiles {
    local ++k
    copy `"`src`k''"' `"`f'"', replace
}
display as text "driftcheck examples write their files to " as result `"`work'"'


* ==============================================================================
* a. Codes an LLM assigned to case notes
* ------------------------------------------------------------------------------
* Situation: an LLM coded twenty case notes from a job-training program into
*   five barrier codes (transport, childcare, schedule, none, other).  A
*   person read every note and confirmed or corrected each code.  A month
*   later the same notes go to the LLM again.
* Reference: the twenty notes with the codes the person confirmed
*   (driftcheck_key.csv), plus the LLM version used.
* Look at: the Agreement row of the scorecard (16 of 20, below the 0.95 set
*   in advance, so it stops), then the rows that changed in the labels
*   detail.  The scorecard is also saved to Excel for the project log.
* ==============================================================================
import delimited using driftcheck_key.csv, clear
driftcheck freeze using key_ref, note("barrier codes checked by hand") ///
    llm("gpt-4o-2024-08-06") replace

import delimited using driftcheck_rerun.csv, clear
* this check stops (r(9)); capture noisily lets the walk-through continue
capture noisily driftcheck barrier using key_ref, id(id) minagree(0.95) ///
    llm("gpt-4o-2024-08-06") saving("scorecard_barrier.xlsx", replace)
display as text "return code: " as result _rc

* the rows behind the stop: three changed codes and one missing answer
driftcheck labels barrier using key_ref, id(id) minagree(0.95) list(10) nostop


* ==============================================================================
* b. Numbers an LLM pulled from a published report
* ------------------------------------------------------------------------------
* Situation: an LLM read the County Health Rankings & Roadmaps 2025 state
*   table and returned twenty values (median household income, premature
*   death, adult obesity, uninsured, child poverty, unemployment, and
*   percent rural), one measure per state.  The twenty state-measure pairs
*   are the test items of the driftcheck study.
* Reference: the twenty values as published, checked by a person against
*   the table (column published of driftcheck_published.csv).
* The LLM answers in column llm_extract are ILLUSTRATIVE: they were written
*   for this example, not returned by an LLM.  Sixteen equal the published
*   value; two are misreads (New York's income with two digits swapped, and
*   Vermont's premature death rate read from the next row of the table,
*   Virginia's); Washington's obesity rate is missing; Colorado's premature
*   death rate is rounded to a whole number.
* Look at: the list of rows that differ.  With the default tolerance (1e-6
*   times the size of the value) every difference here stops the run.
*   tolerance(0.001) allows a difference of 0.1% of the published value,
*   which lets the rounding pass while the misreads and the missing value
*   still stop it.  Choose the tolerance before you look at the results,
*   from the precision the report itself uses.
* ==============================================================================
import delimited using driftcheck_published.csv, clear asdouble
preserve
keep item_id state measure unit published
rename published reported
driftcheck freeze using published_ref, ///
    note("20 CHR&R 2025 state values, checked against the published table") replace
restore
keep item_id llm_extract
rename llm_extract reported

* exact comparison: 3 outside (two misreads and the rounding) and 1 missing;
* this check stops (r(9)); capture noisily lets the walk-through continue
capture noisily driftcheck values reported using published_ref, id(item_id) list(10)
display as text "return code: " as result _rc

* tolerance(0.001): the rounding passes; 2 outside and 1 missing still stop it
capture noisily driftcheck values reported using published_ref, id(item_id) tolerance(0.001)
display as text "return code: " as result _rc

* the scorecard for numbers, with the digit checks at one decimal place;
* the published values mix units, so the digit checks here are rough
driftcheck reported using published_ref, id(item_id) values tolerance(0.001) ///
    digits(1) nostop


* ==============================================================================
* c. Administrative data points the LLM looked up or computed
* ------------------------------------------------------------------------------
* Situation: an LLM was asked for six figures from an agency file, such as
*   group means and counts.  Here the auto data that ship with Stata stand
*   in for the agency file.
* Reference: the six figures computed in Stata from the file itself, which a
*   person can rerun at any time.
* The LLM answers below are ILLUSTRATIVE: written for this example.  Two are
*   rounded to two decimals, one to one decimal, and one count is wrong (24
*   foreign cars rather than 22).
* Look at: how many values fall outside the tolerance, and which.  The
*   tolerance scales with the size of each value, so the prices rounded to
*   the cent pass even the default; mean mpg rounded to one decimal passes
*   at tolerance(0.001); the wrong count never does.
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

clear
quietly set obs 6
generate byte item_id = _n
generate str32 item = ""
generate double reported = .
local labels `" "mean price, domestic" "mean price, foreign" "number of cars" "number of foreign cars" "mean mpg" "largest weight (lbs.)" "'
forvalues i = 1/6 {
    local lab : word `i' of `labels'
    quietly replace item = "`lab'" in `i'
    quietly replace reported = `v`i'' in `i'
}
list, noobs clean
driftcheck freeze using agency_ref, note("six figures computed in Stata from the auto data") replace

* the illustrative LLM answers
clear
input byte item_id double reported
1 6072.42
2 6384.68
3 74
4 24
5 21.3
6 4840
end

* default tolerance (1e-6 times the size of the value): the prices rounded to
* the cent pass, because 0.003 is less than 1e-6 of 6072; mean mpg rounded to
* one decimal and the wrong count are outside;
* this check stops (r(9)); capture noisily lets the walk-through continue
capture noisily driftcheck values reported using agency_ref, id(item_id)
display as text "return code: " as result _rc

* tolerance(0.001): only the wrong count is outside, and it still stops
capture noisily driftcheck values reported using agency_ref, id(item_id) tolerance(0.001)
display as text "return code: " as result _rc


* ==============================================================================
* d. Results from code the LLM wrote
* ------------------------------------------------------------------------------
* Situation: an LLM wrote a regression of price on mpg, weight, and foreign.
*   You reviewed the code and the output once.  Later the LLM rewrites the
*   do-file.
* Reference: the reviewed coefficients, standard errors, N, and fit, saved
*   with driftcheck estimates freeze.
* Look at: the first comparison passes.  A rewrite that drops cars with a
*   missing repair record changes N and the coefficients; a rewrite that adds
*   a covariate adds a term.  Both stop the do-file with r(9), the return code
*   driftcheck uses for drift, so the changed result never reaches a table.
* ==============================================================================
sysuse auto, clear
regress price mpg weight foreign
driftcheck estimates freeze using estimates_ref, note("price model, reviewed") replace

* the same code run again: passes
regress price mpg weight foreign
driftcheck estimates using estimates_ref

* the rewrite changes the sample (74 cars to 69);
* this check stops (r(9)); capture noisily lets the walk-through continue
regress price mpg weight foreign if !missing(rep78)
capture noisily driftcheck estimates using estimates_ref
display as text "return code: " as result _rc

* the rewrite adds a covariate; this check stops (r(9)) too
regress price mpg weight foreign headroom
capture noisily driftcheck estimates using estimates_ref
display as text "return code: " as result _rc


* ==============================================================================
* e. A do-file the LLM edited
* ------------------------------------------------------------------------------
* Situation: a bootstrap do-file sets a seed so its standard errors
*   reproduce.  An LLM edits the do-file and, in passing, removes the
*   set seed line.
* Reference: the seed, random-number generator, version, reps(), and hash of
*   the reviewed do-file, saved with driftcheck code, freeze().
* Look at: the report of seeds and lines that draw random numbers.  The
*   edited do-file draws random numbers with no seed, so the check stops
*   with r(9).  The check reads the do-file as text; it does not run it.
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

* the edited do-file: this check stops (r(9)); capture noisily lets the
* walk-through continue
capture noisily driftcheck code boot_edited.do, compare(boot_code_ref)
display as text "return code: " as result _rc


* ==============================================================================
* f. A downloaded file
* ------------------------------------------------------------------------------
* Situation: a script, perhaps one an LLM wrote, downloads an agency extract
*   each month.  Here a CSV written from the auto data stands in for the
*   download.
* Reference: the file's SHA-256 hash and size, saved with driftcheck file,
*   freeze().
* Look at: the check passes on the same file and stops (r(9)) when one value
*   in the file changed.  A failed download that saved a web page under the
*   data file's name also stops, even without a saved hash.
* ==============================================================================
sysuse auto, clear
keep make price mpg
export delimited using agency_extract.csv, replace
driftcheck file agency_extract.csv, freeze(extract_ref) replace

* the same file: passes
driftcheck file agency_extract.csv, check(extract_ref)

* next month's download has one changed price;
* this check stops (r(9)); capture noisily lets the walk-through continue
quietly replace price = price + 1 in 1
export delimited using agency_extract.csv, replace
capture noisily driftcheck file agency_extract.csv, check(extract_ref)
display as text "return code: " as result _rc

* a download that saved the server's error page; this check stops (r(9))
file open `fh' using "agency_extract.csv", write replace
file write `fh' "<!DOCTYPE html><html><head><title>429 Too Many Requests</title></head></html>" _n
file close `fh'
capture noisily driftcheck file agency_extract.csv
display as text "return code: " as result _rc


* ==============================================================================
* g. Survey weights an LLM helped build
* ------------------------------------------------------------------------------
* Situation: an LLM wrote the code for a post-stratification weight that
*   makes domestic and foreign cars each half of the weighted total (the
*   targets are illustrative).  Later it edits the code and uses 0.6 for
*   foreign cars.
* Reference: the weighted share of each category of foreign, the Kish
*   effective sample size, and the largest weight, saved with driftcheck
*   weights freeze.
* Look at: the weighted margins.  The rebuilt weight passes; the edited one
*   moves the foreign margin from 0.5 to 0.6 and stops (r(9)).
* ==============================================================================
sysuse auto, clear
quietly count if foreign == 1
local nfor = r(N)
generate double w = cond(foreign == 1, 0.5 * _N / `nfor', 0.5 * _N / (_N - `nfor'))
driftcheck weights freeze w using weights_ref, margins(foreign) ///
    note("post-stratified to half domestic, half foreign") replace

* the weight rebuilt by the same code: passes
driftcheck weights w using weights_ref, margins(foreign)

* the edited code; this check stops (r(9)); capture noisily lets the
* walk-through continue
quietly replace w = cond(foreign == 1, 0.6 * _N / `nfor', 0.4 * _N / (_N - `nfor'))
capture noisily driftcheck weights w using weights_ref, margins(foreign)
display as text "return code: " as result _rc


* ==============================================================================
* h. Replicate runs: a stop rule from the LLM's own run-to-run variation
* ------------------------------------------------------------------------------
* Situation: at default settings an LLM does not repeat every answer, so a
*   fixed minagree() is hard to choose.  When you freeze, run the same LLM
*   version and prompt several more times on the same items and save those
*   runs with the reference.
* Reference: the twenty checked codes in answer(), and four further runs in
*   replicates().  Here the four runs are SIMULATED: with probability 0.10
*   each code is replaced by one of the five codes drawn at random, which can
*   be the same code (set seed makes this reproducible).
* Look at: the lines under "Against 4 replicate runs".  A new run with the
*   same amount of variation (18 of 20 agree) passes the replicate-run test
*   but stops under a fixed minagree(0.95); a run in which half the codes
*   move to "other" (11 of 20 agree) stops under the replicate-run rule.
* ==============================================================================
import delimited using driftcheck_key.csv, clear
keep id barrier
set seed 20261220
local codes transport childcare schedule none other
forvalues r = 2/5 {
    generate str9 run`r' = barrier
    quietly replace run`r' = word("`codes'", runiformint(1, 5)) if runiform() < 0.10
}
driftcheck freeze using replicate_ref, answer(barrier) replicates(run2 run3 run4 run5) ///
    note("barrier codes checked by hand; four simulated replicate runs") replace
display as text "mean agreement of the replicate runs with the reference: " ///
    as result %5.3f r(band_p)

* a new run with the usual amount of variation (codes redrawn with probability 0.10)
keep id barrier
generate str9 now = barrier
quietly replace now = word("`codes'", runiformint(1, 5)) if runiform() < 0.10
preserve
drop barrier
rename now barrier
* the replicate-run rule alone: passes
driftcheck labels barrier using replicate_ref, id(id)
* the same run under a fixed minagree(0.95): this check stops (r(9));
* capture noisily lets the walk-through continue
capture noisily driftcheck labels barrier using replicate_ref, id(id) minagree(0.95)
display as text "return code: " as result _rc
restore

* a new run after the LLM changed: each code moves to "other" with
* probability 0.5; the replicate-run rule stops it (r(9)); capture noisily
* lets the walk-through continue
drop now
quietly replace barrier = "other" if runiform() < 0.5
capture noisily driftcheck labels barrier using replicate_ref, id(id)
display as text "return code: " as result _rc


* ==============================================================================
* i. How many test items you need
* ------------------------------------------------------------------------------
* Situation: you are deciding how many items to put in the reference.
* Look at: the first table gives, for each size, the largest change rate a
*   check with no changed rows cannot rule out (13.9% with 20 items, 5.8%
*   with 50).  The second gives the number of items a one-sided exact test
*   needs to detect a fall in agreement from 0.95 to 0.85 with 80% power.
*   Twenty items make a smoke test; use more when small changes matter.
* ==============================================================================
driftcheck power, n(20 30 50 100) p0(0.95) drop(0.10)


* --- back to the starting folder ----------------------------------------------
quietly cd `"`home'"'
display as text _n "driftcheck examples done; files are in " as result `"`work'"'
