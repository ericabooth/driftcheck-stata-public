# driftcheck

Freeze answers and results once, then stop any run that drifts from them,
for Stata 16.0+.

`driftcheck` keeps a fixed answer key and checks each new run against it.
You freeze a reference once: the labels an LLM gave a small set of test
records after a person checked them, or the numbers a calculation produced
when you verified it by an independent route. Every later run compares its
answers or numbers with the reference, and the do-file stops with `r(9)`
when they drift.

- **`driftcheck freeze`** saves the data in memory as the reference, with
  the date, the Stata release, and a note, and signs it with
  `datasignature`. The data in memory are not changed.
- **`driftcheck labels`** compares categorical answers. It reports the share
  that agree, Cohen's kappa (from official `kap`), and each changed answer
  (`transport -> other`), and it stops when agreement falls below
  `minagree()`. By default, any change stops the run.
- **`driftcheck values`** compares numbers within a tolerance and stops when
  any value moves outside it or goes missing.
- **`driftcheck describe`** shows what a reference holds and whether it was
  edited after it was frozen.

Both comparisons check the reference's signature first, so a reference that
someone quietly "corrects" cannot hide a drift.

## Why Stata holds the reference

When an AI assistant helps with an analysis, the assistant is the part that
changes. Vendors release new LLMs, retune sampling settings, change the
system behind an API name that is not pinned to a dated version, and retire
old versions, often with little notice. The same prompt can return a
different label next month, and code the assistant rewrites can return a
different number. The project's own record does not show these changes
unless something checks for them.

Stata is the fixed point. A do-file run under a `version` statement gives the
same result on the same data years later, a `.dta` file does not change
unless someone saves over it, and `datasignature` shows when someone did.
`driftcheck` puts the answer key on that fixed point and makes the check part
of the do-file, so a drift stops the pipeline the day it happens, before a
changed label or number reaches a table. The assistant can propose code and
labels; the frozen reference and Stata decide whether they still agree with
what was verified.

## Install

```stata
net install driftcheck, from("https://raw.githubusercontent.com/ericabooth/driftcheck-stata-public/main/") replace force
help driftcheck
```

The two example files below come with the package. `net get` copies them to
the working directory:

```stata
net get driftcheck, from("https://raw.githubusercontent.com/ericabooth/driftcheck-stata-public/main/") replace
```

## Quick start

```stata
* twenty case notes and the barrier codes an LLM gave them, checked by hand
import delimited using driftcheck_canary.csv, clear varnames(1)
driftcheck freeze using canary_ref, note("barrier codes checked by hand") replace

* a month later the same notes go to the LLM again; compare the new codes
import delimited using driftcheck_rerun.csv, clear varnames(1) stringcols(2)
driftcheck labels barrier using canary_ref, id(id) minagree(0.75)

* numbers: freeze a verified result, then check each rerun against it
sysuse nlsw88, clear
drop if missing(industry)
collapse (mean) wage, by(industry)
driftcheck freeze using wage_ref, note("mean wage, checked against tabstat") replace
driftcheck values wage using wage_ref, id(industry)
```

The `labels` call prints:

```
Reference: canary_ref.dta, frozen 2026-12-09 12:49 (Stata 19.5)
  note:      barrier codes checked by hand
  signature: unchanged since it was frozen
Answers compared: 20 rows on id
  same:        16  (80.0%)
  changed:      3
  missing:      1  (answered before, not now)
  kappa:    0.801

Changed answers (reference -> now):
      1  other -> none
      1  other -> schedule
      1  transport -> other

First changed rows:
  id 11:  transport -> other
  id 15:  other -> none
  id 20:  other -> schedule

Agreement 0.800 meets minagree(0.75).
```

With the default `minagree(1)`, or any threshold above 0.80, the same call
stops the do-file with `r(9)`.

## Syntax

```stata
driftcheck freeze using filename [, note(text) replace]
driftcheck labels varname using filename, id(varlist) [minagree(#) nostop list(#) saving(filename[, replace])]
driftcheck values varname using filename, id(varlist) [tolerance(#) nostop list(#) saving(filename[, replace])]
driftcheck describe using filename
```

- `id()`: variables that identify a row in both files.
- `minagree(#)`: share of reference rows that must agree, 0 to 1; default 1.
- `tolerance(#)`: a value passes when |now - reference| <= # x
  max(1, |reference|); default 1e-6.
- `nostop`: report drift without stopping the do-file.
- `list(#)`: how many differing rows to list (default 10).
- `saving()`: one row per id with the reference value, the current value,
  and a status.

## Stored results

| Result | Contents |
| --- | --- |
| `r(N)` | reference rows compared |
| `r(same)`, `r(changed)`, `r(missing)`, `r(new)` | (`labels`) counts by status |
| `r(agree)`, `r(kappa)`, `r(minagree)` | (`labels`) agreement, Cohen's kappa, threshold |
| `r(within)`, `r(outside)`, `r(missing)`, `r(new)` | (`values`) counts by status |
| `r(maxdiff)`, `r(tolerance)` | (`values`) largest absolute difference, tolerance |
| `r(file)`, `r(frozen)`, `r(note)`, `r(datasignature)` | (`freeze`) what was saved |
| `r(signed)`, `r(changed)` | (`describe`) whether the file is signed and whether it changed |

## Testing

`test_driftcheck.do` freezes the example files and `sysuse nlsw88`, then
checks every count, the kappa against official `kap`, the saved
comparisons, an edited reference, new and dropped rows, numeric codes, the
tolerance rule, and the error codes, and it confirms that the data in memory
are unchanged. Run it in batch from any scratch directory and pass the
package folder as the argument (`stata-mp -b do test_driftcheck.do "<package folder>"`).
Tested on macOS with Stata 16.1 and StataNow 19.5, both with
`set varabbrev off`.

## Changelog

- 0.1.0 (2026-12-09): first release.

## License

MIT. Copyright (c) 2026 Eric A. Booth. See `LICENSE`.
