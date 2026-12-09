{smcl}
{* *! version 0.1.1  2026-12-09}{...}
{vieweralsosee "[D] datasignature" "help datasignature"}{...}
{vieweralsosee "[R] kappa" "help kappa"}{...}
{vieweralsosee "[D] cf" "help cf"}{...}
{vieweralsosee "tripcheck" "help tripcheck"}{...}
{viewerjumpto "Syntax" "driftcheck##syntax"}{...}
{viewerjumpto "Description" "driftcheck##description"}{...}
{viewerjumpto "Why you keep the reference in Stata" "driftcheck##why"}{...}
{viewerjumpto "Options" "driftcheck##options"}{...}
{viewerjumpto "Remarks" "driftcheck##remarks"}{...}
{viewerjumpto "Examples" "driftcheck##examples"}{...}
{viewerjumpto "Stored results" "driftcheck##results"}{...}
{viewerjumpto "Author" "driftcheck##author"}{...}

{title:Title}

{p2colset 5 19 21 2}{...}
{p2col :{cmd:driftcheck} {hline 2}}Freeze answers and results once, then stop any run that drifts from them{p_end}
{p2colreset}{...}


{marker syntax}{...}
{title:Syntax}

{pstd}Save the data in memory as a signed reference

{p 8 16 2}
{cmd:driftcheck freeze using} {it:filename} [{cmd:,} {cmd:note(}{it:text}{cmd:)} {cmd:replace}]

{pstd}Compare categorical answers (labels, codes) with the reference

{p 8 16 2}
{cmd:driftcheck labels} {varname} {cmd:using} {it:filename}{cmd:,}
{cmd:id(}{varlist}{cmd:)} [{cmd:minagree(}{it:#}{cmd:)} {it:common_options}]

{pstd}Compare numbers (estimates, rates, totals) with the reference

{p 8 16 2}
{cmd:driftcheck values} {varname} {cmd:using} {it:filename}{cmd:,}
{cmd:id(}{varlist}{cmd:)} [{cmd:tolerance(}{it:#}{cmd:)} {it:common_options}]

{pstd}Show what a reference contains and whether it changed

{p 8 16 2}
{cmd:driftcheck describe using} {it:filename}

{synoptset 30 tabbed}{...}
{synopthdr :common_options}
{synoptline}
{synopt :{cmd:nostop}}report drift without stopping the do-file{p_end}
{synopt :{cmd:list(}{it:#}{cmd:)}}list up to {it:#} rows that changed; default is {cmd:list(10)}{p_end}
{synopt :{cmd:saving(}{it:filename}[{cmd:, replace}]{cmd:)}}save one row per id with the reference value, the current value, and a status{p_end}
{synoptline}


{marker description}{...}
{title:Description}

{pstd}
{cmd:driftcheck} keeps a fixed answer key and checks each new run against
it.  You freeze a reference once: the labels an LLM gave a small set of test
records after a person checked them, or the numbers a calculation produced
when you verified it by an independent route.  Every later run compares its
answers or numbers with the reference, and the do-file stops with
{cmd:r(9)} when they drift.

{pstd}
{cmd:driftcheck freeze} saves the data in memory to a {cmd:.dta} file with
the date, the Stata release, and a note, and signs it with
{helpb datasignature}.  The data in memory are not changed.

{pstd}
{cmd:driftcheck labels} merges the reference with the data in memory on
{cmd:id()} and counts the answers that are the same, changed, or missing
now.  It reports the share that agree and Cohen's kappa (from official
{helpb kap}), lists the changes by pair (for example
{cmd:transport -> other}), and stops when agreement falls below
{cmd:minagree()}.  The default, {cmd:minagree(1)}, stops on any change.

{pstd}
{cmd:driftcheck values} does the same for numbers.  A value passes when
{bind:|now - reference| <= {cmd:tolerance()} x max(1, |reference|)}, so the
tolerance is absolute for values near zero and relative for large ones.
Any value outside the tolerance, or missing now, stops the run.

{pstd}
Both comparisons first check the reference's signature and stop if the file
was edited after it was frozen.  A reference that someone quietly
"corrects" cannot then hide a drift.


{marker why}{...}
{title:Why you keep the reference in Stata}

{pstd}
When an AI assistant helps with an analysis, the assistant is the part
that changes.  Vendors release new LLMs, retune sampling settings, change
the system behind an API name that is not pinned to a dated version, and
retire old versions, often with little notice.  The same prompt can
return a different label next month, and code the assistant rewrites can
return a different number.  The project's own record does not show these
changes unless something checks for them.

{pstd}
Stata stays the same while the assistant changes.  A do-file run under a
{cmd:version} statement gives the same result on the same data years later,
a {cmd:.dta} file does not change unless someone saves over it, and
{helpb datasignature} shows when someone did.  {cmd:driftcheck} saves the
answer key as a signed {cmd:.dta} file and adds the comparison to your
do-file, so the do-file stops on the day a label or number drifts, before
the changed value reaches a table.  The assistant can propose code and
labels, and the do-file checks them against the reference that a person
verified.

{pstd}
A small set of test records works well for labels: 20 to 50 records whose
correct labels a person has checked, sent to the LLM with every batch.
When the LLM changes, these records show it first.


{marker options}{...}
{title:Options}

{phang}
{cmd:note(}{it:text}{cmd:)} ({cmd:freeze}) stores a note with the
reference, such as what was frozen and how it was checked.
{cmd:describe} and every comparison print it.

{phang}
{cmd:replace} ({cmd:freeze}) replaces an existing reference.  Without it,
{cmd:freeze} refuses to overwrite a file.

{phang}
{cmd:id(}{varlist}{cmd:)} names the variables that identify a row in
both the reference and the data in memory.  They must identify rows
uniquely in both.  Rows in memory that are not in the reference are
counted as new and not compared; rows in the reference that are not in
memory count as missing.

{phang}
{cmd:minagree(}{it:#}{cmd:)} ({cmd:labels}) sets the share of reference
rows that must have the same answer now, between 0 and 1.  The default is
1.  A missing answer counts against agreement.

{phang}
{cmd:tolerance(}{it:#}{cmd:)} ({cmd:values}) sets the allowed difference,
scaled by {bind:max(1, |reference|)}.  The default is 1e-6.  Use 0 for exact
equality.

{phang}
{cmd:nostop} reports drift without stopping.  An edited reference still
stops the run with {cmd:r(9)}.  Use {cmd:nostop} while you look into a
change; leave it off in the pipeline.

{phang}
{cmd:list(}{it:#}{cmd:)} sets how many rows to list: for {cmd:labels}, rows
whose answer changed; for {cmd:values}, rows outside the tolerance or
missing now.  0 lists none.

{phang}
{cmd:saving(}{it:filename}[{cmd:, replace}]{cmd:)} saves the comparison: the
id variables, the current value, the reference value
({it:varname}{cmd:_ref}), and {cmd:status}.  For {cmd:values} it adds
{cmd:difference}.


{marker remarks}{...}
{title:Remarks}

{pstd}
{bf:Freeze only what someone checked.}  {cmd:driftcheck freeze} saves
whatever is in memory, right or wrong.  Freeze labels after a person has reviewed them,
and numbers after they match an independent calculation (a hand
calculation, a published table, or a second method).  Record how in
{cmd:note()}.

{pstd}
{bf:Kappa and agreement.}  Agreement is the share of reference rows with
the same answer now.  Kappa is computed over the rows answered both times
and corrects for the agreement expected by chance, so it falls faster than
agreement when the answers shift toward one category.  It is missing when
fewer than two rows can be compared or {cmd:kap} cannot compute it (for
example, when every answer is the same category).

{pstd}
{bf:String or numeric.}  {cmd:labels} works with string answers or numeric
codes; the variable must be a string in both files or numeric in both.  Strings are
compared exactly, so {cmd:"Transport"} and {cmd:"transport"} differ.
Clean the case and spaces before you freeze and before you compare.

{pstd}
{bf:When driftcheck stops.}  {cmd:labels} and {cmd:values} stop with
{cmd:r(9)} when the answers drift or the reference was edited after it was
frozen.  The results stay in {cmd:r()}, so {cmd:return list} shows the
counts after the stop.  Other errors: {cmd:r(459)} when {cmd:id()} does not
identify rows uniquely; {cmd:r(111)} when the reference lacks the id or
answer variable; {cmd:r(109)} when the answer is a string in one file and
numeric in the other; {cmd:r(2000)} when no rows match on {cmd:id()}, or
when there is nothing to freeze; {cmd:r(601)} when the reference file is not
found; {cmd:r(602)} when {cmd:freeze} would overwrite a file without
{cmd:replace}; and {cmd:r(198)} for an invalid option.

{pstd}
{bf:Tested on.}  macOS, with Stata 16.1 and StataNow 19.5, each with
{cmd:varabbrev} on and off.


{marker examples}{...}
{title:Examples}

{pstd}The example files ship with the package; {cmd:net get} copies them to the working directory.{p_end}
{phang2}{cmd:. net get driftcheck, from("https://raw.githubusercontent.com/ericabooth/driftcheck-stata-public/main/")}{p_end}

{pstd}Twenty case notes and the barrier codes an LLM gave them, after a person checked each code{p_end}
{phang2}{cmd:. import delimited using driftcheck_key.csv, clear}{p_end}
{phang2}{cmd:. driftcheck freeze using key_ref, note("barrier codes checked by hand") replace}{p_end}

{pstd}A month later, the same notes go to the LLM again; compare the new codes.  Sixteen of the twenty agree, so with {cmd:minagree(0.95)} or the default {cmd:minagree(1)} this call would stop the do-file with {cmd:r(9)}.{p_end}
{phang2}{cmd:. import delimited using driftcheck_rerun.csv, clear}{p_end}
{phang2}{cmd:. driftcheck labels barrier using key_ref, id(id) minagree(0.75)}{p_end}

{pstd}Numbers: freeze mean wage by industry once it is verified, then check each rerun{p_end}
{phang2}{cmd:. sysuse nlsw88, clear}{p_end}
{phang2}{cmd:. drop if missing(industry)}{p_end}
{phang2}{cmd:. collapse (mean) wage, by(industry)}{p_end}
{phang2}{cmd:. driftcheck freeze using wage_ref, note("mean wage, checked against tabstat") replace}{p_end}
{phang2}{cmd:. driftcheck values wage using wage_ref, id(industry)}{p_end}

{pstd}Look at a reference{p_end}
{phang2}{cmd:. driftcheck describe using key_ref}{p_end}


{marker results}{...}
{title:Stored results}

{pstd}{cmd:driftcheck labels} stores the following in {cmd:r()}:

{synoptset 20 tabbed}{...}
{p2col 5 20 24 2: Scalars}{p_end}
{synopt:{cmd:r(N)}}reference rows compared{p_end}
{synopt:{cmd:r(same)}}rows with the same answer{p_end}
{synopt:{cmd:r(changed)}}rows with a different answer{p_end}
{synopt:{cmd:r(missing)}}rows answered in the reference and missing now{p_end}
{synopt:{cmd:r(new)}}rows in memory that are not in the reference{p_end}
{synopt:{cmd:r(agree)}}share of reference rows with the same answer{p_end}
{synopt:{cmd:r(kappa)}}Cohen's kappa over rows answered both times{p_end}
{synopt:{cmd:r(minagree)}}the threshold used{p_end}
{p2colreset}{...}

{pstd}{cmd:driftcheck values} stores the following in {cmd:r()}:

{synoptset 20 tabbed}{...}
{p2col 5 20 24 2: Scalars}{p_end}
{synopt:{cmd:r(N)}}reference rows compared{p_end}
{synopt:{cmd:r(within)}}values within the tolerance (or missing in both){p_end}
{synopt:{cmd:r(outside)}}values outside the tolerance{p_end}
{synopt:{cmd:r(missing)}}values in the reference and missing now{p_end}
{synopt:{cmd:r(new)}}rows in memory that are not in the reference{p_end}
{synopt:{cmd:r(maxdiff)}}largest absolute difference{p_end}
{synopt:{cmd:r(tolerance)}}the tolerance used{p_end}
{p2colreset}{...}

{pstd}{cmd:driftcheck freeze} stores {cmd:r(file)}, {cmd:r(frozen)},
{cmd:r(note)}, and {cmd:r(datasignature)}.  {cmd:driftcheck describe}
stores {cmd:r(N)}, {cmd:r(signed)} (1 if the file has a signature),
{cmd:r(changed)} (1 if the data changed after the signature),
{cmd:r(frozen)}, and {cmd:r(note)}.{p_end}


{marker author}{...}
{title:Author}

{pstd}
Eric A. Booth, Sr Researcher, Texas 2036{break}
Support: eric.a.booth@gmail.com{break}
MIT-licensed.  Issues and suggestions at the
{browse "https://github.com/ericabooth/driftcheck-stata-public":GitHub repository}.{p_end}
