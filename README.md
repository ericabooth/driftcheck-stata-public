# driftcheck

`driftcheck` compares new answers from an LLM with answers a person has already
checked, and stops your do-file when too many of them have changed.

Use it if an LLM helps write code for your Stata project, codes text, or pulls
facts and numbers out of documents. Its answers can change when the vendor updates
the LLM, and they can vary a little from one run to the next. `driftcheck` finds
that drift before the analysis uses the changed answers.

It needs Stata 16 or newer with Python set up.

## The approach

Pick a small set of test items from your own project (20 to 50 is typical) and
record, for each one, the answer a person has verified. Saved as a Stata
dataset, this is the **reference**. Examples:

- numbers the LLM pulls from documents, checked against the published source,
  such as a district's enrollment in a state report or a rate in an agency
  table;
- administrative data points the LLM looks up or computes, checked against the
  agency's own file;
- codes the LLM assigns to open-ended survey answers or case notes, checked by
  a person;
- results from code the LLM wrote, such as coefficients and standard errors,
  after you reviewed the code and the output.

You save the reference once with `driftcheck freeze` and then leave it
unchanged; `driftcheck` stores a checksum with it, so a later edit to the file
is detected. Each time you rerun the LLM on the test items, or rerun code built
on its answers, `driftcheck` matches the new answers to the reference row by
row and stops the do-file with `r(9)` when too many changed: below a share of
matching answers you set in advance, outside a tolerance for numbers, or, if
you saved several reruns of the same LLM version with the reference, with less
agreement than those reruns make likely.

`driftcheck` does not judge whether an answer is true. It checks that the LLM
still gives the answers a person already verified, so the quality of the check
depends on the care that went into the reference.

## How the check works

<p align="center"><img src="docs/img/driftcheck_concept.png" width="340" alt="Each new batch of LLM answers is compared with the same reference dataset; batches that agree about as often as reruns of the same LLM version pass, and a batch with much lower agreement stops the do-file"></p>

Each new batch of LLM answers is compared with the same reference dataset (here,
20 case notes whose codes a person checked). A batch that agrees about as often
as reruns of the same LLM version do (the shaded band) passes. When agreement is
lower than those reruns make likely, `driftcheck` stops the do-file before the
analysis uses the answers.

<p align="center"><img src="docs/img/app_driftcheck_flipmap.png" width="720" alt="Flip map: twenty checked records by twenty runs; version A changes are scattered, version B changes the same records in nearly every run"></p>

This chart shows why one rerun is not enough. Rows are 20 checked records and
columns are 20 runs; a dark tile is an answer that differs from the reference. Runs
1 to 10 come from one LLM version and agree on 85 to 100 percent of records with no
change at the vendor, so a fixed 95 percent rule would have stopped run 5 for no
real reason. Runs 11 to 20 come from a later version that changes the
same four records in nearly every run. Simulated data.

<p align="center">
<img src="docs/img/app_driftcheck_refsize.png" width="400" alt="Change rate that a clean rerun cannot rule out, by the number of records in the reference">
<img src="docs/img/app_driftcheck_tolerance.png" width="400" alt="Tolerance rule for numbers: a fixed allowed difference below 1 and a relative one above 1">
</p>

Left: if every record in a rerun agrees, the change rate that still cannot be
ruled out falls from 14 percent with 20 records to 6 percent with 50 and 3
percent with 100 (`driftcheck power` calculates how many records you need). Right: the
rule `driftcheck values` uses for numbers, shown for a tolerance of 0.01: a
fixed allowed difference for values below 1 and a relative one above 1.
Simulated data. The charts are from Booth and Teas, *Applied Program
Evaluation Using Stata* (Chapter 13 and Appendix F).

Most users need only these commands:

- `driftcheck freeze using notes_ref` saves the data in memory as the
  reference file `notes_ref.dta`, with the date, the Stata release, a note, the LLM
  settings you record, and a `datasignature`.
- `driftcheck varname using reference, id()` prints a scorecard: one row
  per check, each marked `pass`, `warn`, `stop`, `info`, or `-` (not run,
  because it needs an option you did not give). `saving()` writes it to
  Excel, CSV, or a Stata dataset.

When a row says `warn` or `stop`, the subcommands show the detail:

| Subcommand | What it checks |
| --- | --- |
| `labels` | categorical answers: agreement with Wilson and exact intervals, kappa, Gwet's AC1, Stuart-Maxwell, a two-sided test against replicate runs, gold answers, a sealed holdout, canary rows, confidence margins, Brier score |
| `values` | numbers within a tolerance; final-digit, 0-or-5, and Benford checks |
| `estimates` | coefficients, standard errors, N, log likelihood, convergence, iterations, sign and significance changes, condition number |
| `weights` | weighted margins, Kish effective sample size, largest weight |
| `code` | `set seed`, `set rng`, `version`, random draws before the seed, `reps()`, `sort` without `stable` in a do-file |
| `file` | a downloaded file's SHA-256 hash and size, and whether it is an error page saved under the data file's name |
| `invariance` | one answer per item across rewordings of a prompt |
| `power` | how many reference rows a check needs |
| `verifylog` | whether a driftcheck log was edited |
| `describe` | the notes and size of a reference, and whether it changed |

## Keeping the reference in Stata

When an AI assistant helps with an analysis, the assistant can change while the
project is under way. Vendors release new LLMs, retune sampling settings, change
the system behind an API name that is not pinned to a dated version, and retire
old versions, sometimes with a few months' notice. The same prompt can
return a different label next month, and code the assistant rewrites can
return a different number. The project's own record does not show these
changes unless you check for them.

A do-file run under a
`version` statement gives the same result on the same data years later, a
`.dta` file does not change unless someone saves over it, and
`datasignature` shows when someone did. `driftcheck` saves the reference as
a signed `.dta` file and adds the comparison to your do-file, so the do-file
stops when labels or numbers have changed by more than the limit you set,
before the changed values reach a table.

The signature detects accidental edits, such as a reference saved over by
mistake. It is a checksum, not a cryptographic seal; for a record that shows
later edits, add `log()` to each check and confirm the log with
`driftcheck verifylog`.

## Install

```stata
net install driftcheck, from("https://raw.githubusercontent.com/ericabooth/driftcheck-stata-public/main/") replace
net get driftcheck, from("https://raw.githubusercontent.com/ericabooth/driftcheck-stata-public/main/") replace
help driftcheck
```

`net get` copies the example data files and `driftcheck_examples.do` to the
working directory. driftcheck uses Python's standard library for SHA-256
hashes; see `help python` to set Python up. No Python packages are needed.

## Quick start

```stata
* twenty case notes and the barrier codes an LLM gave them, checked by hand
import delimited using driftcheck_key.csv, clear
driftcheck freeze using key_ref, note("barrier codes checked by hand") ///
    llm("gpt-4o-2024-08-06") replace

* a month later the same notes go to the LLM again
import delimited using driftcheck_rerun.csv, clear
driftcheck barrier using key_ref, id(id) minagree(0.95) llm("gpt-4o-2024-08-06")
```

The scorecard:

```
driftcheck scorecard: barrier against key_ref.dta (labels)
-------------------------------------------------------------------------------
 Check                        | Result                                | Status
------------------------------+---------------------------------------+--------
 Reference file               | unchanged since 2026-12-20 09:33      | pass
 Agreement                    | 16 of 20 same (80.0%; CI 58.4 to      | stop
                              | 91.9%); minimum 0.950                 |
 Below replicate runs?        | not checked; freeze with answer() and | -
                              | replicates()                          |
 Too stable (cache)?          | not checked; needs replicates()       | -
 Kappa and AC1                | kappa 0.801, AC1 0.803                | info
 Changes lean one way?        | Stuart-Maxwell p = 0.558              | pass
 Change rate, upper bound     | 40.1% (one-sided exact bound)         | info
 Accuracy on gold answers     | not checked; add gold()               | -
 Sealed holdout               | not checked; add holdout()            | -
 Canary rows                  | not checked; add canary()             | -
 Less sure of same answers?   | not checked; add margin()             | -
 Calibration (Brier)          | not checked; add prob() and gold()    | -
 LLM settings                 | same as at freeze                     | pass
-------------------------------------------------------------------------------
stop: 1   warn: 0   (- marks a check that needs an option; see help driftcheck)
driftcheck stops: 1 check(s) failed; driftcheck labels shows the rows
```

`driftcheck labels barrier using key_ref, id(id) minagree(0.95) nostop`
then lists the three changed codes and counts the one missing answer. Add
`saving()` to see which row it is.

## Examples

`driftcheck_examples.do` has applied scenarios. You can run each one
separately, and each starts with a comment on the situation, what goes in the
reference, and what to look at in the output. After `net get driftcheck`
(or from a clone of this repository), type `do driftcheck_examples.do`; it
writes its files to a folder under `c(tmpdir)`.

a. Codes an LLM assigned to case notes: freeze, the scorecard, the changed
   rows, and the scorecard saved to Excel.
b. Numbers an LLM pulled from a published report: twenty County Health
   Rankings & Roadmaps 2025 state values in `driftcheck_published.csv`,
   compared with an illustrative set of LLM answers at two tolerances, with
   the digit checks.
c. Figures an LLM looked up or computed from an agency file (the auto data
   stand in for it), checked against the values Stata computes.
d. Results from code an LLM wrote: a reviewed regression, then rewrites that
   change the sample or add a covariate and stop the do-file.
e. A do-file an LLM edited that lost its `set seed` line.
f. A downloaded file: its saved hash, a changed copy, and an error page saved
   under the data file's name.
g. Survey weights an LLM helped build: frozen weighted margins, then an
   edited weight that moves them.
h. Replicate runs: a stop rule from simulated reruns compared with a fixed
   `minagree()`.
i. How many test items you need, with `driftcheck power`.

## Choosing the threshold

You must give `minagree()` or freeze the reference with replicate runs.
Replicate runs are the better choice: run the same LLM version and prompt
several times when you freeze, and pass the runs to `replicates()`:

```stata
driftcheck freeze using key_ref, answer(barrier) replicates(run2 run3 run4) replace
```

driftcheck stores their mean agreement with the reference answers, p0. A later
run with k of N rows in agreement is compared with a binomial(N, p0)
distribution in both directions. If P(X <= k) is below `alpha()`, agreement
is lower than the LLM's own run-to-run variation makes likely, and the run
stops. If P(X >= k) is below `alpha()` and p0 < 1, agreement is higher than
that variation makes likely; identical answers from an LLM that varied at
freeze often mean the answers came from a cache or a saved file, and
driftcheck warns.

`driftcheck power` shows what a reference of a given size can detect. With
20 rows that all agree, change rates up to 13.9% cannot be ruled out
(one-sided 95% exact bound); with 50 rows, up to 5.8%.

## Formulas

The share that agree is the number of reference rows whose answer is
unchanged, divided by the number of reference rows; a row with no answer now
counts as a disagreement. Cohen's kappa (from official `kap`) and Gwet's AC1
use only the rows answered in both files:

$$\kappa = \frac{p_o - p_e}{1 - p_e}, \quad p_e = \sum_c p^{\text{ref}}_c p^{\text{now}}_c; \qquad \text{AC1} = \frac{p_o - p_e^{\gamma}}{1 - p_e^{\gamma}}, \quad p_e^{\gamma} = \frac{1}{K-1}\sum_c \pi_c (1 - \pi_c)$$

where $\pi_c$ is the mean of $p^{\text{ref}}_c$ and $p^{\text{now}}_c$ and
$K$ is the number of codes. In the quick-start example, 16 of 20 rows agree
(0.800); on the 19 rows answered both times, kappa is 0.801 and AC1 is 0.803.

`driftcheck values` passes a value when

$$\lvert x^{\text{now}}_i - x^{\text{ref}}_i \rvert \le \tau \cdot \max\left(1, \lvert x^{\text{ref}}_i \rvert\right)$$

where $\tau$ is `tolerance()`. For reference values between -1 and 1 the
tolerance is an absolute difference; for larger values it is a relative one.

The Kish effective sample size of weights $w_i$ is $(\sum w_i)^2 / \sum w_i^2$.

## Related tools

Barrie, Palaiologou, and Törnberg (2024,
[arXiv:2407.02039](https://arxiv.org/abs/2407.02039)) score how stable LLM
annotations are across repeated runs and rewordings of a prompt, using
intercoder reliability statistics, in the Python package `promptstability`.
driftcheck uses the same idea, with replicate runs as a reliability
baseline, and adds to it:

1. It tests a later run against the baseline in both directions. Agreement
   that is too low stops the do-file, and agreement that is higher than the
   baseline makes likely gives a warning.
2. It compares with a saved, human-checked reference and gold answers, so
   change can be told apart from error.
3. It adds checks for changes that leave overall agreement intact: holdout,
   canaries, margins, and calibration.
4. It covers numbers, estimates, weights, random-number settings, and
   downloaded files as well as labels.
5. It runs inside Stata, with signed references and a hash-chained log.

Camuffo et al. (2026, [arXiv:2601.02370](https://arxiv.org/abs/2601.02370))
describe a protocol that freezes a hashed audit set, reruns it item by
item, and fails a pipeline when kappa falls by a set amount. In R,
`quallmer` validates LLM coding against human codes; in Python, `pdrift`
compares outputs with a frozen baseline against a noise floor from
replicate samples.

## Testing

`test_driftcheck.do` tests every subcommand, the counts, kappa
against official `kap`, AC1 and the Wilson interval by hand, the
replicate-run test in both directions, the silent-drift checks, digit
checks, estimates after a changed sample and changed standard errors,
weights after broken margins, seeds in do-files, error pages saved as data,
an edited log, the scorecard's Excel and CSV output, and the error codes.
Run it in batch from a scratch directory, with the package folder in the path
and as the argument
(`stata-mp -b do "<package folder>/test_driftcheck.do" "<package folder>"`).
Stata names the log after the last argument; it ends with
`ALL DRIFTCHECK TESTS PASSED`.
`tests/battery_<group>.do` has more tests, in groups (core, labels,
silent, values, scorecard, estimates, weights, codefile, invpowlog,
examples), that check every subcommand and option against hand
calculations. Run each through a short wrapper do-file that sets
`global pkgroot "<package folder>"` and then runs the group file; each log
ends with `BATTERY <group> PASSED`.
Tested on macOS with StataNow 19.5 and Python 3.9, with `varabbrev` on and
off. Without Python, `driftcheck` stops with r(198) and says that Python is
needed.

## Changelog

- 0.2.5 (2026-12-27): `code` and `file` accept a leading `~`. `file` reads
  files whose first line has any length. `gold()`, `prob()`, and the other
  options that name a variable may name the answer itself. `code` and `file`
  refuse one existing reference in both `freeze()` and `compare()` or
  `check()`.
- 0.2.4 (2026-12-27): `log()` takes a new file or an existing driftcheck log, and `saving()` and
  `freeze()` take a name other than the file being checked.
- 0.2.3 (2026-12-27): `code` counts `seed()` and `rseed()` options as seeds.
  `labels` with `saving()` accepts any variable and id names.
- 0.2.2 (2026-12-26): `driftcheck file` prints the first line of a web page or
  error message exactly as the file has it.
- 0.2.1 (2026-12-20): `driftcheck_examples.do` (applied scenarios) and
  `driftcheck_published.csv` (20 County Health Rankings 2025 state values),
  both copied with `net get`. `values` stops with r(2000) when no rows match,
  as `labels` does.
- 0.2.0 (2026-12-20): the scorecard is the default. New subcommands
  `estimates`, `weights`, `code`, `file`, `invariance`, `power`, and
  `verifylog`. `freeze` stores replicate runs and LLM settings. `labels`
  adds intervals, AC1, Stuart-Maxwell, the two-sided replicate-run test, and
  gold, holdout, canary, margin, and Brier checks. `values` adds digit
  checks. `log()` writes a hash-chained log. Give `minagree()` or save
  replicate runs; an unsigned reference needs `allowunsigned`. Python is
  required, for SHA-256 hashes.
- 0.1.1 (2026-12-09): documentation update.
- 0.1.0 (2026-12-09): first release.

## Companion book

`driftcheck` is used in Chapter 13 and Appendix F of:

Booth, E. A., and E. Teas. January 2027. *Applied Program Evaluation Using Stata:
A Practical Workflow from Data to Deliverables*. Austin, TX: Applied Evidence Press.
<https://ericabooth.github.io/applied-evaluation-stata/>

## Author and license

Eric A. Booth, Sr Researcher, Texas 2036 (eric.a.booth@gmail.com).

MIT. Copyright (c) 2026 Eric A. Booth. See `LICENSE`.
