{smcl}
{* *! version 0.2.5  2026-12-27}{...}
{vieweralsosee "[D] datasignature" "help datasignature"}{...}
{vieweralsosee "[R] kappa" "help kappa"}{...}
{vieweralsosee "[R] symmetry" "help symmetry"}{...}
{vieweralsosee "[R] set seed" "help set seed"}{...}
{vieweralsosee "[P] python" "help python"}{...}
{vieweralsosee "tripcheck" "help tripcheck"}{...}
{viewerjumpto "Syntax" "driftcheck##syntax"}{...}
{viewerjumpto "Description" "driftcheck##description"}{...}
{viewerjumpto "The scorecard" "driftcheck##scorecard"}{...}
{viewerjumpto "Keeping the reference in Stata" "driftcheck##why"}{...}
{viewerjumpto "Options" "driftcheck##options"}{...}
{viewerjumpto "Methods" "driftcheck##methods"}{...}
{viewerjumpto "Tips for checking computations" "driftcheck##tips"}{...}
{viewerjumpto "Related tools" "driftcheck##related"}{...}
{viewerjumpto "Examples" "driftcheck##examples"}{...}
{viewerjumpto "Stored results" "driftcheck##results"}{...}
{viewerjumpto "References" "driftcheck##references"}{...}
{viewerjumpto "Author" "driftcheck##author"}{...}

{title:Title}

{p2colset 5 19 21 2}{...}
{p2col :{cmd:driftcheck} {hline 2}}Check for LLM drift: compare new LLM answers and results with a saved, human-checked reference dataset, and stop the do-file when they change{p_end}
{p2colreset}{...}


{marker syntax}{...}
{title:Syntax}

{pstd}One table of every check that applies (the default){p_end}

{p 8 16 2}
{cmd:driftcheck} [{cmd:scorecard}] {varname} {cmd:using} {it:reference}{cmd:,}
{cmd:id(}{varlist}{cmd:)} [{cmd:values} {cmd:minagree(}{it:#}{cmd:)}
{it:check_options} {it:setting_options}
{cmd:saving(}{it:file}{cmd:.xlsx}|{cmd:.csv}|{cmd:.dta}[{cmd:, replace}]{cmd:)}
{cmd:nostop} {cmd:log(}{it:file}{cmd:)}]

{pstd}Save the data in memory as a signed reference{p_end}

{p 8 16 2}
{cmd:driftcheck freeze using} {it:reference} [{cmd:,} {cmd:note(}{it:text}{cmd:)}
{cmd:answer(}{varname}{cmd:)} {cmd:replicates(}{varlist}{cmd:)} {it:setting_options} {cmd:replace}]

{pstd}The checks one at a time, with full detail{p_end}

{p2colset 9 36 38 2}{...}
{p2col :{cmd:driftcheck labels} {varname} {cmd:using} ...}categorical answers against the reference{p_end}
{p2col :{cmd:driftcheck values} {varname} {cmd:using} ...}numbers against the reference, within a tolerance{p_end}
{p2col :{cmd:driftcheck estimates} [{cmd:freeze}] {cmd:using} ...}the last estimation results against saved reference results{p_end}
{p2col :{cmd:driftcheck weights} [{cmd:freeze}] {varname} {cmd:using} ...}survey or balancing weights against saved reference summaries{p_end}
{p2col :{cmd:driftcheck code} {it:dofile} ...}random-number settings in a do-file{p_end}
{p2col :{cmd:driftcheck file} {it:filename} ...}a downloaded or saved file against its saved checksum{p_end}
{p2col :{cmd:driftcheck invariance} {varname} ...}one answer per item across rewordings of a prompt{p_end}
{p2col :{cmd:driftcheck power} ...}how many reference rows a check needs{p_end}
{p2col :{cmd:driftcheck verifylog using} {it:file}}confirm a driftcheck log has not been edited{p_end}
{p2col :{cmd:driftcheck describe using} {it:reference}}the notes and size of a reference, and whether it changed{p_end}
{p2colreset}{...}

{pstd}{it:setting_options} record how the answers were produced: {cmd:llm()},
{cmd:fingerprint()}, {cmd:temperature()}, {cmd:seed()}, and {cmd:prompt()}.
{it:check_options} are the options of {cmd:labels} (or, with {cmd:values}, of
{cmd:values}) other than {cmd:list()}, such as {cmd:gold()}, {cmd:holdout()},
{cmd:canary()}, {cmd:margin()}, {cmd:prob()}, {cmd:tolerance()}, and
{cmd:digits()}.  If the variable has the name of a subcommand, such as
{cmd:code}, write {cmd:driftcheck scorecard code using} ....  The full syntax of
each subcommand is under
{help driftcheck##options:Options}.{p_end}

{pstd}
{cmd:driftcheck} requires Stata 16 or newer with Python set up (see
{helpb python}).  It computes SHA-256 hashes with Python's standard
library, so you do not need to install any Python packages.  Without Python,
{cmd:driftcheck} stops with {cmd:r(198)} and says that Python is needed.


{marker description}{...}
{title:Description}

{pstd}
{cmd:driftcheck} compares new answers from an LLM with answers a person has
already checked, and stops your do-file when too many of them have changed.
Use it if an LLM helps write code for your Stata project, codes text, or pulls
facts and numbers out of documents.  Its answers can change when the
vendor updates the LLM, and they can vary a little from one run to the next.
{cmd:driftcheck} finds that drift before the analysis uses the changed answers.

{pstd}
To start, pick a small set of test items from your own project (20
to 50 is typical) and record, for each one, the answer a person has verified.
Saved as a Stata dataset, this is the {it:reference}.  Examples:

{phang2}o numbers the LLM pulls from documents, checked against the published
source, such as a district's enrollment in a state report or a rate in an
agency table;{p_end}
{phang2}o administrative data points the LLM looks up or computes, checked
against the agency's own file;{p_end}
{phang2}o codes the LLM assigns to open-ended survey answers or case notes,
checked by a person;{p_end}
{phang2}o results from code the LLM wrote, such as coefficients and standard
errors, after you reviewed the code and the output.{p_end}

{pstd}
You save the reference once with {cmd:driftcheck freeze} and then leave it
unchanged.  {cmd:driftcheck} stores a checksum with it, so a later edit to the
file is detected.  Each time you rerun the LLM on the test items, or rerun code
built on its answers, {cmd:driftcheck} matches the new answers to the reference
row by row.  It stops the do-file with {cmd:r(9)} when the share of matching
answers is below a minimum you set in advance or when numbers are outside a
tolerance.  If you saved several reruns of the same LLM version with the
reference, it also stops when agreement is lower than those reruns make likely.

{pstd}
{cmd:driftcheck} does not judge whether an answer is true.  It checks that the
LLM still gives the answers a person already verified, so the quality of the
check depends on the care that went into the reference.

{pstd}
Most users need only these commands.  {cmd:driftcheck freeze} saves the reference.
{cmd:driftcheck} {it:varname} {cmd:using} {it:reference}{cmd:, id()} prints
the scorecard, which has one row per check, each marked {cmd:pass}, {cmd:warn},
{cmd:stop}, {cmd:info}, or {cmd:-} (not run, because it needs an option
or data you did not supply).  When a row says {cmd:warn} or {cmd:stop}, run
the subcommand named for it ({cmd:labels} or {cmd:values}) to see the rows
behind the result.

{pstd}
The other subcommands check parts of an analysis that an LLM may write or
run for you: estimation results ({cmd:estimates}), weights ({cmd:weights}),
the random-number settings of a do-file ({cmd:code}), and a downloaded file
({cmd:file}).


{marker scorecard}{...}
{title:The scorecard}

{pstd}
The scorecard runs every check the data and options allow and prints one
table.  For categorical answers (the default) it reports:

{p2colset 9 38 40 2}{...}
{p2col :Reference file}whether the reference file was edited after it was saved{p_end}
{p2col :Agreement}the share of reference rows with the same answer, with a Wilson interval, against {cmd:minagree()}{p_end}
{p2col :Below replicate runs?}whether agreement is lower than the LLM's own run-to-run variation makes likely (needs {cmd:replicates()} at freeze){p_end}
{p2col :Too stable (cache)?}whether agreement is higher than that variation makes likely, which happens when answers come from a cache or a saved earlier run{p_end}
{p2col :Kappa and AC1}chance-corrected agreement{p_end}
{p2col :Changes lean one way?}the Stuart-Maxwell test of whether the shares of the codes moved{p_end}
{p2col :Change rate, upper bound}the largest change rate consistent with the data{p_end}
{p2col :Accuracy on gold answers}agreement with checked answers, then and now ({cmd:gold()}){p_end}
{p2col :Sealed holdout}agreement on rows never used to write the prompt ({cmd:holdout()}){p_end}
{p2col :Canary rows}rows with an unambiguous answer that any working LLM should get right ({cmd:canary()}){p_end}
{p2col :Less sure of same answers?}whether the LLM's confidence fell on answers that did not change ({cmd:margin()}){p_end}
{p2col :Calibration (Brier)}stated probabilities against gold answers ({cmd:prob()} and {cmd:gold()}){p_end}
{p2col :LLM settings}whether the LLM version, fingerprint, temperature, seed, or prompt differ from those stored at freeze{p_end}
{p2colreset}{...}

{pstd}
With {cmd:values}, the scorecard reports the share of values within
tolerance and, with {cmd:digits()}, the digit checks described under
{help driftcheck##methods:Methods}.

{pstd}
{cmd:saving()} writes the table to Excel ({cmd:.xlsx}), CSV ({cmd:.csv}), or a
Stata dataset (any other extension) for a project log or a report appendix.


{marker why}{...}
{title:Keeping the reference in Stata}

{pstd}
When an LLM helps with an analysis, the LLM can change while the
project is under way.  Vendors release new LLMs, retune sampling settings, change the
system behind an API name that is not pinned to a dated version, and retire
old versions, sometimes with a few months' notice.  The same prompt can
return a different label next month, and code the LLM rewrites can
return a different number.  The project's own record does not show these
changes unless you check for them.

{pstd}
A do-file run under a
{cmd:version} statement gives the same result on the same data years later,
a {cmd:.dta} file does not change unless someone saves over it, and
{helpb datasignature} shows when someone did.  {cmd:driftcheck} saves the
reference as a signed {cmd:.dta} file and adds the comparison to your
do-file, so the do-file stops when labels or numbers have changed by more than
the limit you set, before the changed values reach a table.

{pstd}
The signature detects accidental edits, such as a reference saved over by
mistake.  It covers the values, the variable names, and the storage types, not
labels, notes, or the settings stored at freeze.  It is a checksum, not a
cryptographic seal: someone who edits the
file and runs {cmd:datasignature set} again can make the edit pass.  For a
record that shows later edits, add {cmd:log()} to each check; see
{help driftcheck##methods:the hash-chained log}.


{marker options}{...}
{title:Options}

{dlgtab:freeze}

{p 8 16 2}
{cmd:driftcheck freeze using} {it:reference} [{cmd:,} {cmd:note(}{it:text}{cmd:)}
{cmd:answer(}{varname}{cmd:)} {cmd:replicates(}{varlist}{cmd:)}
{cmd:llm(}{it:text}{cmd:)} {cmd:fingerprint(}{it:text}{cmd:)}
{cmd:temperature(}{it:text}{cmd:)} {cmd:seed(}{it:text}{cmd:)}
{cmd:prompt(}{it:file or text}{cmd:)} {cmd:replace}]

{phang}
{cmd:note(}{it:text}{cmd:)} stores a note with the reference, such as what
was frozen and how a person checked it.  Every comparison prints it.

{phang}
{cmd:answer(}{varname}{cmd:)} and {cmd:replicates(}{varlist}{cmd:)} are used
together.  {cmd:answer()} names the reference answers.  {cmd:replicates()} names
the answers from two or more further runs of the same LLM version with the
same prompt, made at the same time.  driftcheck stores the mean, lowest, and
highest agreement of the replicates with {cmd:answer()}.  Later comparisons
then test a new run against this run-to-run variation (see
{help driftcheck##methods:Methods}), so you need not choose
{cmd:minagree()} by hand.

{phang}
{cmd:llm()}, {cmd:fingerprint()}, {cmd:temperature()}, {cmd:seed()}, and
{cmd:prompt()} record how the answers were produced: the dated LLM version
(for example {cmd:gpt-4o-2024-08-06}), the {cmd:system_fingerprint} or
similar build identifier the API returned, and the sampling settings.
{cmd:prompt()} takes the prompt file (or the prompt text) and stores its
SHA-256 hash.  Give the same options at comparison time; the scorecard and
the subcommands warn when a setting differs.

{phang}
{cmd:replace} replaces an existing reference.  Without it, {cmd:freeze}
refuses to overwrite a file.

{dlgtab:labels and the scorecard}

{p 8 16 2}
{cmd:driftcheck labels} {varname} {cmd:using} {it:reference}{cmd:,}
{cmd:id(}{varlist}{cmd:)} [{cmd:minagree(}{it:#}{cmd:)} {cmd:alpha(}{it:#}{cmd:)}
{cmd:level(}{it:#}{cmd:)} {cmd:gold(}{it:var}{cmd:)} {cmd:holdout(}{it:var}{cmd:)}
{cmd:canary(}{it:var}{cmd:)} {cmd:gap(}{it:#}{cmd:)} {cmd:margin(}{it:var}{cmd:)}
{cmd:prob(}{it:var}{cmd:)} {it:setting_options} {cmd:list(}{it:#}{cmd:)}
{cmd:saving(}{it:file}[{cmd:, replace}]{cmd:)} {cmd:nostop} {cmd:allowunsigned}
{cmd:log(}{it:file}{cmd:)}]

{phang}
{cmd:id(}{varlist}{cmd:)} names the variables that identify a row in both
the reference and the data in memory.  Rows in memory that are not in the
reference are counted as new and not compared; rows in the reference that
are not in memory count as missing.

{phang}
{cmd:minagree(}{it:#}{cmd:)} sets the share of reference rows, between 0 and
1, that must have the same answer now.  A missing answer counts against
agreement, unless the reference answer is missing too, which counts as the same.
You must give {cmd:minagree()} or freeze the reference with
{cmd:replicates()}; with both, either rule can stop the run.  {cmd:minagree(1)}
stops on any change.  An LLM at default settings rarely repeats every
answer, so that value often stops a run when nothing about the LLM has
changed.

{phang}
{cmd:alpha(}{it:#}{cmd:)} sets the significance level for the replicate-run
test, the Stuart-Maxwell test, and the margin test.  The default is 0.05.

{phang}
{cmd:level(}{it:#}{cmd:)} sets the confidence level of the intervals.

{phang}
{cmd:gold(}{it:var}{cmd:)} names a variable in the reference that contains the
correct answers, as checked by a person.  The reference answers and the
answers now are both scored against it.  Agreement with the reference shows
change, and agreement with gold shows whether the change made the answers worse.

{phang}
{cmd:holdout(}{it:var}{cmd:)} names a 0/1 variable in the reference that marks
rows kept out of prompt development.  When agreement on the other rows
exceeds agreement on the holdout rows by more than {cmd:gap()} (default
0.10), driftcheck warns that the prompt may have been tuned to the
reference.

{phang}
{cmd:canary(}{it:var}{cmd:)} names a 0/1 variable in the reference that marks
canary rows: records whose answer is beyond dispute.  Any change on a canary
row is a warning.

{phang}
{cmd:margin(}{it:var}{cmd:)} names a numeric variable, in both files, that
measures how sure the LLM was of each answer (for example, the difference
between the log-probabilities of the first and second choices).  driftcheck
compares the margins on rows whose answer did not change, with a one-sided
signed-rank test.  Falling margins often come before changed answers.

{phang}
{cmd:prob(}{it:var}{cmd:)} names the probability the LLM gave its answer, in
both files.  With {cmd:gold()}, driftcheck reports the Brier score then and
now.

{phang}
{cmd:list(}{it:#}{cmd:)} ({cmd:labels} only, not the scorecard) lists up to
{it:#} rows whose answer changed.  The default is 10.

{phang}
{cmd:saving(}{it:file}[{cmd:, replace}]{cmd:)} for {cmd:labels} saves one row
per id with the reference answer ({it:varname}{cmd:_ref}; a {it:varname}
longer than 28 characters is cut to its first 28 before {cmd:_ref}), the answer now,
and {cmd:status}.  A leading underscore is added to a new name that
is already the name of {it:varname} or an id.  For the scorecard it saves the
table.  {it:file} cannot be the reference itself, the {cmd:prompt()} file, or
the {cmd:log()} file ({cmd:r(602)}).

{phang}
{cmd:nostop} reports drift without stopping.  An edited reference still
stops the run.

{phang}
{cmd:allowunsigned} allows a reference that has no data signature, such as a
file not made by {cmd:driftcheck freeze}.  Without it, such a reference stops
the run, because edits to it cannot be detected.

{phang}
{cmd:log(}{it:file}{cmd:)} appends a line to a hash-chained log; see
{help driftcheck##methods:Methods}.  {it:file} is a new file or a log that
driftcheck started; driftcheck does not write to any other existing file.

{phang}
{cmd:values} (scorecard only) treats {it:varname} as numbers and runs the
{cmd:values} checks.

{dlgtab:values}

{p 8 16 2}
{cmd:driftcheck values} {varname} {cmd:using} {it:reference}{cmd:,}
{cmd:id(}{varlist}{cmd:)} [{cmd:tolerance(}{it:#}{cmd:)} {cmd:digits(}{it:#}{cmd:)}
{cmd:alpha(}{it:#}{cmd:)} {it:setting_options} {cmd:list(}{it:#}{cmd:)}
{cmd:saving()} {cmd:nostop} {cmd:allowunsigned} {cmd:log()}]

{phang}
{cmd:tolerance(}{it:#}{cmd:)} sets the allowed difference, scaled by
{bind:max(1, |reference|)}.  The default is 1e-6.  Use 0 for exact equality.

{phang}
{cmd:digits(}{it:#}{cmd:)} turns on the digit checks at {it:#} decimal
places: the share of values ending in 0 or 5, the spread of final digits,
and, when the values span at least two orders of magnitude, the first digits
against Benford's law.  Each test warns only when the values now fail it and
the reference values did not.

{dlgtab:estimates}

{p 8 16 2}
{cmd:driftcheck estimates freeze using} {it:reference} [{cmd:,} {cmd:note()} {cmd:replace}]{p_end}
{p 8 16 2}
{cmd:driftcheck estimates using} {it:reference} [{cmd:,} {cmd:tolerance(}{it:#}{cmd:)}
{cmd:seratio(}{it:#}{cmd:)} {cmd:level(}{it:#}{cmd:)} {cmd:list()} {cmd:nostop}
{cmd:allowunsigned} {cmd:log()}]

{pstd}
{cmd:freeze} saves the coefficients, standard errors, number of
observations, log likelihood, convergence flag, iteration count, and the
condition number of the variance matrix from the last estimation command.
The comparison stops when a coefficient is outside {cmd:tolerance()}, a
standard error differs by more than {cmd:seratio()} (default 0.10, that is,
10%), a term appears in one result only, N differs, or a model that
converged at freeze no longer converges.  It warns about sign changes,
significance changes at {cmd:level()}, and a variance matrix more than ten
times closer to singular.

{dlgtab:weights}

{p 8 16 2}
{cmd:driftcheck weights} [{cmd:freeze}] {varname} [{it:if}] [{it:in}] {cmd:using}
{it:reference} [{cmd:,} {cmd:margins(}{varlist}{cmd:)} {cmd:tolerance(}{it:#}{cmd:)}
{cmd:essdrop(}{it:#}{cmd:)} {cmd:maxratio(}{it:#}{cmd:)} {cmd:note()} {cmd:replace}
{cmd:nostop} {cmd:allowunsigned} {cmd:log()}]

{pstd}
This check is for raking, post-stratification, or inverse-probability weights.
driftcheck stores the weighted share of each category of each
{cmd:margins()} variable, the Kish effective sample size, the largest
weight, the 99th percentile, and the coefficient of variation.  It stops
when a weighted margin moves outside {cmd:tolerance()}, and warns when the
effective sample size, as a share of n, falls by more than {cmd:essdrop()}
(default 0.10) or the largest weight grows by more than {cmd:maxratio()}
times (default 2).

{dlgtab:code}

{p 8 16 2}
{cmd:driftcheck code} {it:dofile} [{cmd:,} {cmd:freeze(}{it:reference}{cmd:)}
{cmd:compare(}{it:reference}{cmd:)} {cmd:replace} {cmd:nostop} {cmd:allowunsigned} {cmd:log()}]

{pstd}
This check reads a do-file (for example, one an LLM wrote or rewrote) and reports its
{cmd:set seed}, {cmd:set rng}, and {cmd:version} statements, the lines that
draw random numbers ({cmd:bootstrap}, {cmd:simulate}, {cmd:permute},
{cmd:sample}, {cmd:runiform()}, {cmd:rnormal()}, {cmd:vce(bootstrap)},
{cmd:bayes:}, {cmd:mi impute}, and others), {cmd:reps()} counts, and
{cmd:sort} commands without {cmd:stable}.  A {cmd:seed()} or
{cmd:rseed()} option, as in {cmd:bootstrap, seed(1):}, counts as a seed.  It stops
when the do-file draws random numbers and never sets a seed.  It warns when the
first draw comes before the first seed, and when a {cmd:version} before 14 means
that {cmd:set seed} selects the older KISS generator.  With {cmd:freeze()} it
saves these settings and the do-file's hash.  With {cmd:compare()} it stops
when the seed or generator changed and warns when {cmd:version} or
{cmd:reps()} changed.  The check reads the text of the do-file and does not run
it, so it does not find seeds set inside a called do-file or ado-file.
{cmd:freeze()} and {cmd:compare()} cannot name the same existing reference.  To
replace a reference, compare first and freeze in a second call.

{dlgtab:file}

{p 8 16 2}
{cmd:driftcheck file} {it:filename} [{cmd:,} {cmd:freeze(}{it:reference}{cmd:)}
{cmd:check(}{it:reference}{cmd:)} {cmd:minsize(}{it:#}{cmd:)} {cmd:allowchange}
{cmd:replace} {cmd:nostop} {cmd:allowunsigned} {cmd:log()}]

{pstd}
This check is for data downloaded by a script, including a script an LLM wrote.
driftcheck records the file's size and SHA-256 hash and reads its first
line.  A file that starts like a web page or an error message
({cmd:<!DOCTYPE}, {cmd:<html}, "access denied", "404 not found",
"too many requests", and similar) stops the run, as does a file smaller than
{cmd:minsize()} bytes.  These are the usual signs of a download that failed
without an error: the script saved the server's error page under the data
file's name.  An empty file passes unless you give {cmd:minsize(1)}.  With
{cmd:check()}, a file that differs from the saved hash
stops the run.  Add {cmd:allowchange} when the source is expected to change
and you only want the error-page check.  {cmd:freeze()} and {cmd:check()} cannot
name the same existing reference.

{dlgtab:invariance}

{p 8 16 2}
{cmd:driftcheck invariance} {varname}{cmd:,} {cmd:id(}{varlist}{cmd:)}
{cmd:variant(}{varname}{cmd:)} {cmd:minagree(}{it:#}{cmd:)} [{cmd:list()} {cmd:level()}
{cmd:nostop} {cmd:log()}]

{pstd}
The data must have one row per item and prompt wording ({cmd:variant()}).  The
wordings can be, for example, one question with the answer options reordered, or
with an irrelevant sentence added.  The share of items with the same answer under
every wording must reach {cmd:minagree()}.  A missing answer counts as an answer,
so an item with no answer under every wording counts as the same.

{dlgtab:power}

{p 8 16 2}
{cmd:driftcheck power} [{cmd:,} {cmd:n(}{it:numlist}{cmd:)} {cmd:p0(}{it:#}{cmd:)}
{cmd:drop(}{it:#}{cmd:)} {cmd:alpha(}{it:#}{cmd:)} {cmd:power(}{it:#}{cmd:)}
{cmd:maxn(}{it:#}{cmd:)}]

{pstd}
{cmd:power} prints, for each reference size in {cmd:n()}, the largest change rate that a
check with no changed rows cannot rule out (one-sided exact bound
{bind:1 - alpha^(1/n)}), and the number of rows a one-sided exact test needs
to detect a fall in agreement from {cmd:p0()} to {cmd:p0()} - {cmd:drop()}.
The search for that number stops at {cmd:maxn()} rows (default 2000).

{dlgtab:verifylog}

{p 8 16 2}
{cmd:driftcheck verifylog using} {it:file}

{pstd}
{cmd:verifylog} recomputes the hash chain of a log written by {cmd:log()} and
stops when a line was edited or reordered, or when a line with lines after it was
removed.  It cannot detect lines cut from the end of the file.  To detect that,
keep a copy of the last hash.


{marker methods}{...}
{title:Methods}

{pstd}
{bf:Agreement and intervals.}  Agreement is the share of reference rows with
the same answer now; rows missing now count as disagreements.  The interval
is the Wilson score interval (from {helpb cii}).  The upper bound on the
change rate is one minus the lower limit of a one-sided exact
(Clopper-Pearson) interval.  When every row agrees, this bound is
{bind:1 - alpha^(1/N)}: with 20 rows and alpha 0.05, change rates up to 13.9%
cannot be ruled out; with 50 rows, up to 5.8%.  Because of these bounds, a
reference of 20 rows is suitable for a quick check but not for a precise
measurement.

{pstd}
{bf:Kappa and AC1.}  Cohen's kappa (from {helpb kap}) and Gwet's AC1 are
computed over the rows answered both times.  Kappa falls sharply when one
category dominates even if agreement is high; AC1 is less affected by
that, so driftcheck reports both.

{pstd}
{bf:The replicate-run test.}  Run the same LLM version and prompt several
times when you freeze, and pass the runs to {cmd:replicates()}.  Their mean
agreement with the frozen answers, p0, measures how much the LLM's answers
vary when nothing has changed.  A later run with k of N rows in agreement is
compared with a binomial(N, p0) distribution in both directions.  If
{bind:P(X <= k)} < {cmd:alpha()}, agreement is lower than the LLM's own
variation makes likely, and the run stops.  If every replicate agreed on every
row, p0 is 1 and any change stops the run.  If {bind:P(X >= k)} <
{cmd:alpha()} and p0 < 1, agreement is higher than that variation makes
likely, and driftcheck warns, because identical answers from an LLM that varied at
freeze often mean the answers came from a cache or a saved file and not from
a new call.  The test treats rows as independent with a common change rate,
which is an approximation.  With few replicates, p0 is itself uncertain.

{pstd}
{bf:Stuart-Maxwell.}  When answers change, {helpb symmetry} tests whether
the shares of the codes moved (marginal homogeneity).  A small p-value means
the changes lean one way, for example many codes moving to "other", rather
than scattering.  The test uses one degree of freedom fewer than the number of
codes, also when some codes never change, which makes it conservative.

{pstd}
{bf:Gold, holdout, and canaries.}  Agreement with the reference measures
change, and agreement with checked answers measures accuracy.  A sealed holdout
guards against tuning the prompt until it reproduces the reference.  Canary
rows have answers beyond dispute, so a miss points to a change in how the
LLM follows instructions and not to a hard case.

{pstd}
{bf:Digit checks.}  Numbers that were computed tend to have evenly spread
final digits, while numbers that were typed, rounded, or estimated by eye tend to
end in 0 or 5.  Values spanning several orders of magnitude often follow
Benford's law in their first digits.  driftcheck compares the values now
with the reference values, so a dataset that never fits these patterns
does not raise a warning.  These checks signal that values may have been
produced differently.  They do not show that any value is wrong.

{pstd}
{bf:The hash-chained log.}  {cmd:log()} appends one tab-separated line per
check: sequence, time, check, reference, LLM, fingerprint, N, statistic,
status, details, the previous line's hash, and the SHA-256 of all of these.
Because each line includes the hash of the line before it, editing a line, or
deleting one that has lines after it, breaks the chain from that point, and
{cmd:verifylog} reports where.


{marker tips}{...}
{title:Tips for checking computations}

{pstd}
When an LLM writes or runs analysis code, a result can change because the
LLM changed the code, because the code calls a random-number generator
differently, or because a numerical routine stopped at a different point.
The tips below come from routine practice in survey statistics and
econometrics.  Each names what to freeze and compare with the subcommands
above.

{phang}
{bf:Finding the source of a change.}  When a result changes, first rerun the same
do-file on the same machine.  Drift here points to random numbers or sort
order.  Next, run it on another Stata version or machine, where drift points to
the software.  Only then compare a do-file the LLM regenerated.  Freeze the
do-file with {cmd:driftcheck code, freeze()} so you can tell which step changed.

{phang}
{bf:Maximum likelihood.}  Freeze {cmd:e(converged)}, the iteration count, and
the log likelihood with {cmd:driftcheck estimates freeze}.  A model that
stops converging, takes many more iterations, or reaches a different log
likelihood found a different maximum.  In {cmd:logit} and {cmd:probit},
"variable omitted because of collinearity" or perfect-prediction notes signal
separation, so compare the terms reported.

{phang}
{bf:Raking and calibration weights.}  Weights that no longer reproduce the
control totals are wrong, whatever else changed.  Freeze the weighted
margins with {cmd:driftcheck weights freeze, margins()}.  A fall in the
effective sample size or a much larger maximum weight means a few cases now
have more influence on each estimate.

{phang}
{bf:Inverse-probability weights and matching.}  Freeze the effective sample
size and the largest weight.  Check balance after weighting with standardized
mean differences (0.10 is the threshold most often cited; see Austin 2009).

{phang}
{bf:Random numbers.}  Stata's {cmd:set seed} selects the 64-bit Mersenne
Twister ({cmd:mt64}) under version 14 or later and the older {cmd:kiss32}
generator under earlier versions, so a {cmd:version} line changes the draws.
{cmd:set rng} and {cmd:set rngstream} change them too.  {cmd:sort} breaks ties
in a random order unless you add {cmd:stable} or {cmd:set sortseed}.  In
Python, NumPy's legacy {cmd:np.random.seed} (Mersenne Twister) and
{cmd:default_rng} (PCG64) give different draws for the same seed, so code an
LLM moves from one to the other changes every bootstrap and simulation.

{phang}
{bf:Bootstrap and simulation.}  With a fixed seed, the same do-file returns
the same standard errors.  When the seed or {cmd:reps()} changes, compare the
standard errors with {cmd:seratio()} and do not expect them to be equal.  The
Monte Carlo error of a bootstrap standard error shrinks roughly with the
square root of the number of replications.

{phang}
{bf:Defaults that differ between languages.}  scikit-learn's
{cmd:LogisticRegression} applies an L2 penalty by default, so its
coefficients differ from Stata's {cmd:logit} unless the penalty is turned
off.  Quantiles differ by definition.  Of the nine in Hyndman and Fan (1996),
{cmd:pctile} and {cmd:_pctile} use the second, or the sixth with
{cmd:altdef}; {cmd:centile} uses the sixth; and R and NumPy use the seventh
by default.

{phang}
{bf:Lasso and variable selection.}  Compare the set of selected variables
(the Jaccard overlap that {cmd:estimates} reports) and the signs, not only
the coefficients.

{phang}
{bf:Principal components, factors, and clusters.}  A component's sign is
arbitrary, so align signs before you compare loadings.  Cluster numbers are
also arbitrary, so compare cluster assignments with an agreement measure such as
the adjusted Rand index and not by label.

{phang}
{bf:Bayesian estimation.}  Compare chains with the rank-normalized R-hat
(below 1.01) and the effective sample size (at least 400) recommended by
Vehtari et al. (2021) before you compare posterior summaries.

{phang}
{bf:Numerical and substantive tolerance.}  A numerical tolerance asks whether the
computation reproduces.  A substantive tolerance asks whether the change would
alter a conclusion.  Keep the two separate.  {cmd:tolerance()} sets the numerical
one.  Decide the substantive one before you look at the drift.


{marker related}{...}
{title:Related tools}

{pstd}
Barrie, Palaiologou, and Törnberg (2024) score how stable LLM annotations are
across repeated runs and across rewordings of a prompt, using intercoder
reliability statistics, in the Python package {cmd:promptstability}.
driftcheck uses the same idea, with replicate runs as a reliability
baseline, and adds to it:

{phang2}1. It tests a later run against the baseline in both directions.  The
do-file stops when agreement is lower than the baseline makes likely, so the
baseline sets the stop rule.{p_end}
{phang2}2. It compares with a frozen, human-checked reference and gold answers,
so change can be told apart from error.{p_end}
{phang2}3. It adds checks for changes that leave overall agreement intact:
holdout, canaries, margins, and calibration.{p_end}
{phang2}4. It covers numbers, estimates, weights, random-number settings, and
downloaded files as well as labels.{p_end}
{phang2}5. It runs inside a Stata do-file and can stop it, with signed references
and a hash-chained log.{p_end}

{pstd}
{cmd:invariance} is the closest counterpart to the rewording part of
{cmd:promptstability}.

{pstd}
Camuffo et al. (2026) describe a protocol that freezes a hashed audit set,
reruns it item by item, and fails a pipeline when kappa falls by a set
amount.  In R, {cmd:quallmer} validates LLM coding against human codes with
agreement statistics.  In Python, {cmd:pdrift} compares outputs with a frozen
baseline against a noise floor from replicate samples.


{marker examples}{...}
{title:Examples}

{pstd}The package includes the example files; {cmd:net get} copies them to the working directory.{p_end}
{phang2}{cmd:. net get driftcheck, from("https://raw.githubusercontent.com/ericabooth/driftcheck-stata-public/main/")}{p_end}

{pstd}Twenty case notes and the barrier codes an LLM gave them, after a person checked each code{p_end}
{phang2}{cmd:. import delimited using driftcheck_key.csv, clear}{p_end}
{phang2}{cmd:. driftcheck freeze using key_ref, note("barrier codes checked by hand") llm("gpt-4o-2024-08-06") replace}{p_end}

{pstd}A month later the same notes go to the LLM again.  Sixteen of the twenty agree, so the scorecard marks agreement as {cmd:stop} and the do-file stops with {cmd:r(9)}.{p_end}
{phang2}{cmd:. import delimited using driftcheck_rerun.csv, clear}{p_end}
{phang2}{cmd:. driftcheck barrier using key_ref, id(id) minagree(0.95) llm("gpt-4o-2024-08-06")}{p_end}

{pstd}See the rows behind the result, without stopping{p_end}
{phang2}{cmd:. driftcheck labels barrier using key_ref, id(id) minagree(0.95) nostop}{p_end}

{pstd}Numbers: freeze mean wage by industry once it is verified, then check each rerun{p_end}
{phang2}{cmd:. sysuse nlsw88, clear}{p_end}
{phang2}{cmd:. drop if missing(industry)}{p_end}
{phang2}{cmd:. collapse (mean) wage, by(industry)}{p_end}
{phang2}{cmd:. driftcheck freeze using wage_ref, note("mean wage, checked against tabstat") replace}{p_end}
{phang2}{cmd:. driftcheck values wage using wage_ref, id(industry)}{p_end}

{pstd}Estimates: freeze a reviewed model, then compare the model an LLM-written do-file fits{p_end}
{phang2}{cmd:. sysuse auto, clear}{p_end}
{phang2}{cmd:. regress price mpg weight foreign}{p_end}
{phang2}{cmd:. driftcheck estimates freeze using price_ref, replace}{p_end}
{phang2}{cmd:. regress price mpg weight foreign, vce(robust)}{p_end}
{phang2}{cmd:. driftcheck estimates using price_ref, nostop}{p_end}

{pstd}A downloaded file (substitute your own file name): freeze its checksum, then check each new download{p_end}
{phang2}{cmd:. driftcheck file county_rates.csv, freeze(county_file_ref) replace}{p_end}
{phang2}{cmd:. driftcheck file county_rates.csv, check(county_file_ref)}{p_end}

{pstd}Random-number settings in a do-file an LLM rewrote (substitute your own do-file and a reference frozen with {cmd:code, freeze()}){p_end}
{phang2}{cmd:. driftcheck code bootstrap_ses.do, compare(bootstrap_code_ref)}{p_end}

{pstd}How many reference rows to detect a fall in agreement from 0.95 to 0.85{p_end}
{phang2}{cmd:. driftcheck power, p0(0.95) drop(0.10)}{p_end}

{pstd}Keep a log of every check, and confirm it later{p_end}
{phang2}{cmd:. import delimited using driftcheck_rerun.csv, clear}{p_end}
{phang2}{cmd:. driftcheck barrier using key_ref, id(id) minagree(0.75) log(driftcheck.log)}{p_end}
{phang2}{cmd:. driftcheck verifylog using driftcheck.log}{p_end}

{pstd}{bf:Applied examples.}{p_end}

{pstd}Numbers an LLM pulled from a published report.  {cmd:driftcheck_published.csv}
has twenty state values from the County Health Rankings & Roadmaps 2025
table (column {cmd:published}, checked against the table) and a set of LLM
answers ({cmd:llm_extract}).  The LLM answers are illustrative, written for
this example: two misreads, one missing value, and one value rounded to a
whole number.  Freeze the published values as the reference, then compare.
At {cmd:tolerance(0.001)} the rounding passes, and the misreads and the missing
value are outside.  Without {cmd:nostop} they would stop the do-file.{p_end}
{phang2}{cmd:. import delimited using driftcheck_published.csv, clear asdouble}{p_end}
{phang2}{cmd:. preserve}{p_end}
{phang2}{cmd:. keep item_id state measure unit published}{p_end}
{phang2}{cmd:. rename published reported}{p_end}
{phang2}{cmd:. driftcheck freeze using published_ref, note("CHR&R 2025 values, checked") replace}{p_end}
{phang2}{cmd:. restore}{p_end}
{phang2}{cmd:. keep item_id llm_extract}{p_end}
{phang2}{cmd:. rename llm_extract reported}{p_end}
{phang2}{cmd:. driftcheck values reported using published_ref, id(item_id) tolerance(0.001) nostop}{p_end}

{pstd}Survey weights an LLM helped build: freeze the weighted margins of a
post-stratification weight, then check the weight each time the code that
builds it is rerun or edited.  A weight that no longer gives the frozen
margins stops the run.{p_end}
{phang2}{cmd:. sysuse auto, clear}{p_end}
{phang2}{cmd:. quietly count if foreign == 1}{p_end}
{phang2}{cmd:. generate double w = cond(foreign == 1, 0.5*_N/r(N), 0.5*_N/(_N - r(N)))}{p_end}
{phang2}{cmd:. driftcheck weights freeze w using weights_ref, margins(foreign) replace}{p_end}
{phang2}{cmd:. driftcheck weights w using weights_ref, margins(foreign)}{p_end}

{pstd}A walk-through of applied scenarios (case-note codes, published
numbers, figures from an agency file, estimates, an edited do-file, a
downloaded file, survey weights, replicate runs, and the number of test
items) is in {cmd:driftcheck_examples.do}.  It writes its files to a
folder under {cmd:c(tmpdir)}.{p_end}
{phang2}{cmd:. net get driftcheck, from("https://raw.githubusercontent.com/ericabooth/driftcheck-stata-public/main/")}{p_end}
{phang2}{cmd:. do driftcheck_examples.do}{p_end}


{marker results}{...}
{title:Stored results}

{pstd}
Results stay in {cmd:r()} after a stop, so {cmd:return list} shows them.

{pstd}{cmd:driftcheck} (scorecard): {cmd:r(stops)}, {cmd:r(warnings)}.

{pstd}{cmd:driftcheck labels}:

{synoptset 22 tabbed}{...}
{synopt:{cmd:r(N)}}reference rows compared{p_end}
{synopt:{cmd:r(same)}, {cmd:r(changed)}}rows with the same or a different answer{p_end}
{synopt:{cmd:r(missing)}, {cmd:r(new)}}rows missing now; rows not in the reference{p_end}
{synopt:{cmd:r(agree)}}share of reference rows with the same answer{p_end}
{synopt:{cmd:r(agree_lb)}, {cmd:r(agree_ub)}}Wilson interval{p_end}
{synopt:{cmd:r(agree_lb_exact)}, {cmd:r(agree_ub_exact)}}exact interval{p_end}
{synopt:{cmd:r(diff_ub)}}one-sided exact upper bound on the change rate{p_end}
{synopt:{cmd:r(kappa)}, {cmd:r(ac1)}}Cohen's kappa and Gwet's AC1{p_end}
{synopt:{cmd:r(p_sm)}}Stuart-Maxwell p-value{p_end}
{synopt:{cmd:r(p_low)}, {cmd:r(p_high)}}replicate-run test, each direction{p_end}
{synopt:{cmd:r(band_p)}}mean replicate agreement stored at freeze{p_end}
{synopt:{cmd:r(gold_ref)}, {cmd:r(gold_now)}}accuracy on gold answers{p_end}
{synopt:{cmd:r(agree_holdout)}, {cmd:r(agree_working)}}agreement on holdout and other rows{p_end}
{synopt:{cmd:r(canary_failed)}}canary rows that changed{p_end}
{synopt:{cmd:r(margin_p)}}one-sided signed-rank p-value for margins{p_end}
{synopt:{cmd:r(brier_ref)}, {cmd:r(brier_now)}}Brier scores{p_end}
{synopt:{cmd:r(warnings)}, {cmd:r(too_high)}}warnings; 1 if agreement was implausibly high{p_end}
{synopt:{cmd:r(minagree)}}threshold used (missing if none){p_end}

{pstd}{cmd:driftcheck values}: {cmd:r(N)}, {cmd:r(within)}, {cmd:r(outside)},
{cmd:r(missing)}, {cmd:r(new)}, {cmd:r(maxdiff)}, {cmd:r(tolerance)},
{cmd:r(warnings)}, and with {cmd:digits()}, {cmd:r(p_heap)},
{cmd:r(p_lastdigit)}, {cmd:r(p_benford)}, the same p-values for the reference
({cmd:r(p_lastdigit_ref)}, {cmd:r(p_benford_ref)}), and the shares of values
ending in 0 or 5 now and in the reference ({cmd:r(heap_now)}, {cmd:r(heap_ref)}).

{pstd}{cmd:driftcheck estimates}: {cmd:r(N_terms_outside)},
{cmd:r(N_se_outside)}, {cmd:r(sign_changes)}, {cmd:r(sig_changes)},
{cmd:r(terms_unmatched)}, {cmd:r(jaccard)}, {cmd:r(cond_now)}.

{pstd}{cmd:driftcheck weights}: {cmd:r(ess)}, {cmd:r(ess_ref)},
{cmd:r(margins_differ)}, {cmd:r(warnings)}.

{pstd}{cmd:driftcheck code}: {cmd:r(seeds)}, {cmd:r(rng)}, {cmd:r(versions)},
{cmd:r(reps)}, {cmd:r(hash)}, {cmd:r(draws)}, {cmd:r(warnings)}.

{pstd}{cmd:driftcheck file}: {cmd:r(bytes)}, {cmd:r(hash)}, {cmd:r(method)},
and with {cmd:check()}, {cmd:r(same)}.

{pstd}{cmd:driftcheck invariance}: {cmd:r(N)}, {cmd:r(consistent)}, {cmd:r(share)}.
{cmd:driftcheck power}: {cmd:r(n)}, {cmd:r(power)}.
{cmd:driftcheck verifylog}: {cmd:r(N)}, {cmd:r(broken)} (0 if intact).
{cmd:driftcheck freeze}: {cmd:r(file)}, {cmd:r(frozen)}, {cmd:r(note)},
{cmd:r(datasignature)}, and with {cmd:replicates()}, {cmd:r(band_p)},
{cmd:r(band_min)}, {cmd:r(band_max)}, {cmd:r(band_R)}.
{cmd:driftcheck describe}: {cmd:r(N)}, {cmd:r(signed)}, {cmd:r(changed)},
{cmd:r(frozen)}, {cmd:r(note)}.

{pstd}
{bf:Return codes.}  {cmd:r(9)} drift, an edited reference, or an unsigned
reference without {cmd:allowunsigned}; {cmd:r(459)} {cmd:id()} does not
identify rows; {cmd:r(111)} a variable is missing from the reference;
{cmd:r(109)} string in one file, numeric in the other; {cmd:r(2000)} no
rows match, or nothing to freeze; {cmd:r(601)} file not found; {cmd:r(602)}
{cmd:freeze} would overwrite without {cmd:replace}, or two options name one
file; {cmd:r(603)} the folder
cannot be written; {cmd:r(301)} no
estimation results; {cmd:r(198)} an invalid option, or Python not set up.

{pstd}
{cmd:driftcheck} was tested on macOS with StataNow 19.5 and Python 3.9.


{marker references}{...}
{title:References}

{phang}
Austin, P. C. 2009.  Balance diagnostics for comparing the distribution of
baseline covariates between treatment groups in propensity-score matched
samples.  {it:Statistics in Medicine} 28: 3083-3107.

{phang}
Barrie, C., E. Palaiologou, and P. Törnberg.  2024.  Prompt stability
scoring for text annotation with large language models.  arXiv:2407.02039.

{phang}
Camuffo, A., A. Gambardella, S. Kazemi, J. Malachowski, and A. Pandey.
2026.  Variance-aware LLM annotation for strategy research: Sources,
diagnostics, and a protocol for reliable measurement.  arXiv:2601.02370.

{phang}
Gwet, K. L.  2008.  Computing inter-rater reliability and its variance in
the presence of high agreement.  {it:British Journal of Mathematical and}
{it:Statistical Psychology} 61: 29-48.

{phang}
Hyndman, R. J., and Y. Fan.  1996.  Sample quantiles in statistical
packages.  {it:American Statistician} 50: 361-365.

{phang}
Vehtari, A., A. Gelman, D. Simpson, B. Carpenter, and P.-C. Bürkner.  2021.
Rank-normalization, folding, and localization: An improved R-hat for
assessing convergence of MCMC.  {it:Bayesian Analysis} 16: 667-718.


{title:Companion book}

{pstd}
{cmd:driftcheck} is used in Chapter 13 and Appendix F of:{p_end}

{phang}
Booth, E. A., and E. Teas.  January 2027.
{it:Applied Program Evaluation Using Stata: A Practical Workflow from Data to}
{it:Deliverables}.  Austin, TX: Applied Evidence Press.
{browse "https://ericabooth.github.io/applied-evaluation-stata/"}{p_end}


{marker author}{...}
{title:Author}

{pstd}
Eric A. Booth, Sr Researcher, Texas 2036{break}
Support: eric.a.booth@gmail.com{break}
MIT-licensed.  Issues and suggestions at the
{browse "https://github.com/ericabooth/driftcheck-stata-public":GitHub repository}.{p_end}
