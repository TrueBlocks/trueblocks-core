package main

import (
	"os"
	"path/filepath"
	"strings"
	"testing"
)

// A code that floods one month must not outrank one used steadily in every month (#4148)
func Test_Rank_EqualVotePerMonth(t *testing.T) {
	tl := newTally()
	// month 1: the burst owns 1,000 of 1,010 calls; the steady code has 10
	for i := 0; i < 1000; i++ {
		tl.add("2017-12", "0xburst000", "0xa", true)
	}
	for i := 0; i < 10; i++ {
		tl.add("2017-12", "0xsteady00", "0xb", true)
	}
	// months 2 to 4: the steady code is half of each month's 20 calls; the burst is gone
	for _, m := range []string{"2018-01", "2018-02", "2018-03"} {
		for i := 0; i < 10; i++ {
			tl.add(m, "0xsteady00", "0xb", true)
			tl.add(m, "0xknown000", "0xc", false) // known: counts toward the month, never a candidate
		}
	}
	got := rank(tl)
	if len(got) != 2 {
		t.Fatalf("want 2 candidates (known codes are not candidates), got %d", len(got))
	}
	if got[0].key != "0xsteady00" {
		t.Errorf("want the steady code first, got %s (scores %.3f, %.3f)", got[0].key, got[0].score, got[1].score)
	}
	if got[1].count != 1000 {
		t.Errorf("the burst should still count 1,000 uses, got %d", got[1].count)
	}
}

// When no contract that uses a code is verified, another verified contract's identical definition
// is used, but only if it fits the data the sample saw
func Test_FromElsewhere_MustFit(t *testing.T) {
	dir := t.TempDir()
	answer := `{"abi":[` +
		`{"type":"function","name":"register","inputs":[{"name":"name","type":"bytes32"}],"outputs":[]},` +
		`{"type":"event","name":"Register","anonymous":false,"inputs":[{"name":"addr","type":"address","indexed":true},{"name":"name","type":"bytes32","indexed":false}]}` +
		`],"proxyResolution":{"isProxy":false,"implementations":[]}}`
	must(os.WriteFile(filepath.Join(dir, "0xfc8ba967d47f659d6dfd71fb9b6bfb43e76e01d5.json"), []byte(answer), 0644))
	src := &sourcify{cacheDir: dir}

	fn := entry{"type": "function", "name": "register", "inputs": []any{map[string]any{"name": "name", "type": "bytes32"}}}
	fnKey, _, _ := keyOf(fn)
	if fnKey != "0xe1fa8e84" {
		t.Fatalf("register(bytes32) should hash to 0xe1fa8e84, got %s", fnKey)
	}
	if e := src.fromElsewhere(candidate{key: fnKey, inputBytes: 32}); e == nil || e["name"] != "register" {
		t.Errorf("a 32-byte input fits register(bytes32): want it, got %v", e)
	}
	if e := src.fromElsewhere(candidate{key: fnKey, inputBytes: 64}); e != nil {
		t.Errorf("a 64-byte input does not fit register(bytes32): want nothing, got %v", e)
	}
	if e := src.fromElsewhere(candidate{key: "0x12345678", inputBytes: 32}); e != nil {
		t.Errorf("a code no cached ABI defines: want nothing, got %v", e)
	}

	ev := entry{"type": "event", "name": "Register", "anonymous": false, "inputs": []any{
		map[string]any{"name": "addr", "type": "address", "indexed": true},
		map[string]any{"name": "name", "type": "bytes32", "indexed": false},
	}}
	evKey, _, _ := keyOf(ev) // topic and one indexed input
	if e := src.fromElsewhere(candidate{key: evKey}); e == nil || e["name"] != "Register" {
		t.Errorf("same topic and indexed count: want the event, got %v", e)
	}
	topic := strings.SplitN(evKey, "\t", 2)[0]
	if e := src.fromElsewhere(candidate{key: topic + "\t2"}); e != nil {
		t.Errorf("same topic but two indexed inputs in the data: want nothing, got %v", e)
	}
}

// Both sample layouts give the same columns once the monthly batch number is dropped
func Test_Sample_BothLayouts(t *testing.T) {
	write := func(path, text string) {
		must(os.MkdirAll(filepath.Dir(path), 0755))
		must(os.WriteFile(path, []byte(text), 0644))
	}
	single := t.TempDir()
	write(filepath.Join(single, "traces.tsv"), "100\t0\t\tcall\t0xto\t0xa9059cbb\t138\t0x\t2\n")
	write(filepath.Join(single, "logs.tsv"), "100\t0xemitter\t0xtopic\t2\t66\n")

	monthly := t.TempDir()
	write(filepath.Join(monthly, "2016-01", "traces.tsv"), "1\t100\t0\t\tcall\t0xto\t0xa9059cbb\t138\n")
	write(filepath.Join(monthly, "2016-01", "logs.tsv"), "1\t100\t0xemitter\t0xtopic\t2\t66\n")
	write(filepath.Join(monthly, "2016-02", "traces.tsv"), "1\t200\t0\t\tcall\t0xto\t0xa9059cbb\t138\n")
	must(os.MkdirAll(filepath.Join(monthly, "sourcify"), 0755)) // not a month: skipped

	collect := func(dir, file string) []string {
		out := []string{}
		eachSampleLine(dir, file, func(month string, f []string) {
			out = append(out, month+" "+strings.Join(f[1:7], ","))
		})
		return out
	}
	if got := collect(single, "traces.tsv"); len(got) != 1 || got[0] != "all 0,,call,0xto,0xa9059cbb,138" {
		t.Errorf("single layout traces: %v", got)
	}
	got := collect(monthly, "traces.tsv")
	if len(got) != 2 || got[0] != "2016-01 0,,call,0xto,0xa9059cbb,138" || got[1] != "2016-02 0,,call,0xto,0xa9059cbb,138" {
		t.Errorf("monthly layout traces: %v", got)
	}
	logs := []string{}
	eachSampleLine(monthly, "logs.tsv", func(month string, f []string) { logs = append(logs, month+" "+strings.Join(f, ",")) })
	if len(logs) != 1 || logs[0] != "2016-01 100,0xemitter,0xtopic,2,66" {
		t.Errorf("monthly layout logs (a month without logs.tsv is skipped): %v", logs)
	}
	if n := len(sampleMonths(monthly)); n != 2 {
		t.Errorf("want 2 months (the sourcify folder is not one), got %d", n)
	}
}
