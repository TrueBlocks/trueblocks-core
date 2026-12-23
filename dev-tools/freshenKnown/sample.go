package main

import (
	"os"
	"path/filepath"
	"regexp"
	"sort"
)

// A sample folder comes in one of two layouts:
//
//   - monthly (sample-months.sh, #4147): one subfolder per month, named YYYY-MM, each holding
//     traces.tsv and logs.tsv whose lines begin with a batch number
//   - single (the older sample.sh): traces.tsv and logs.tsv directly in the folder, read as one month
//
// With the batch number dropped, both lay out their columns alike:
//
//	traces.tsv  block, txIndex, error, callType, to, input[:10], input length, ...
//	logs.tsv    block, address, topic0, indexed count, data length

var monthName = regexp.MustCompile(`^\d{4}-\d{2}$`)

// sampleMonth is one month of a sample: its name, its folder, and whether its lines carry a batch number
type sampleMonth struct {
	name     string
	dir      string
	hasBatch bool
}

// sampleMonths returns the months of a sample folder in order
func sampleMonths(sampleDir string) []sampleMonth {
	if _, err := os.Stat(filepath.Join(sampleDir, "traces.tsv")); err == nil {
		return []sampleMonth{{name: "all", dir: sampleDir}}
	}
	entries, err := os.ReadDir(sampleDir)
	must(err)
	months := []sampleMonth{}
	for _, e := range entries {
		if e.IsDir() && monthName.MatchString(e.Name()) {
			months = append(months, sampleMonth{name: e.Name(), dir: filepath.Join(sampleDir, e.Name()), hasBatch: true})
		}
	}
	sort.Slice(months, func(i, j int) bool { return months[i].name < months[j].name })
	return months
}

// eachSampleLine calls fn for every line of one file (traces.tsv or logs.tsv) in every month, with
// the batch number removed so both layouts give the same columns. A month without the file is skipped.
func eachSampleLine(sampleDir, file string, fn func(month string, f []string)) {
	for _, m := range sampleMonths(sampleDir) {
		path := filepath.Join(m.dir, file)
		if _, err := os.Stat(path); err != nil {
			continue
		}
		eachLine(path, func(f []string) {
			if m.hasBatch {
				if len(f) < 2 {
					return
				}
				f = f[1:]
			}
			fn(m.name, f)
		})
	}
}
