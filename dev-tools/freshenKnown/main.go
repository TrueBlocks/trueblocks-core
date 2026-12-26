// freshenKnown rebuilds the tool-made part of the known ABI set. See README.md.
package main

import (
	"bufio"
	"encoding/hex"
	"encoding/json"
	"fmt"
	"io"
	"net/http"
	"os"
	"path/filepath"
	"regexp"
	"sort"
	"strconv"
	"strings"
	"time"

	"github.com/TrueBlocks/trueblocks-chifra/v6/pkg/config"
	"github.com/ethereum/go-ethereum/accounts/abi"
)

const (
	depthByUse  = 5000 // missing functions, and missing events, to ask about, in ranked order; every one found is added
	perKindWide = 100  // more of each, ranked by how many contracts use them (see pick)
	depthWide   = 1000 // how far down that second list to ask
	triesPerSig = 3    // contracts to try for each missing signature, most used first
	firstTries  = 1    // found only past the first contract tried (counted in the progress report)
	askEvery    = time.Second
	sourcifyURL = "https://sourcify.dev/server/v2/contract/1/"
	historyDir  = "known-020"       // one file per contract on the history list
	namesFile   = "names/names.tsv" // contract names from the cached answers, for review (#4113)
	freshDir    = "known-025"       // the most-used signatures the rest of the set lacks
)

// entry is one item of an ABI file, kept whole so names and outputs survive
type entry map[string]any

func main() {
	if len(os.Args) == 3 && os.Args[1] == "guesses" {
		runGuesses(os.Args[2])
		return
	}
	if len(os.Args) == 3 && os.Args[1] == "names" {
		runNames(os.Args[2])
		return
	}
	if len(os.Args) != 2 {
		fmt.Println("usage: freshenKnown <sample-folder>")
		fmt.Println("       freshenKnown guesses <sample-folder>")
		fmt.Println("       freshenKnown names <sample-folder>")
		os.Exit(1)
	}
	sampleDir := os.Args[1]
	root := repoRoot()
	knownDir := filepath.Join(root, "src", "other", "install", "abis")
	cacheDir := filepath.Join(sampleDir, "sourcify")
	must(os.MkdirAll(cacheDir, 0755))

	// 1. What the hand-made part of the known set already decodes
	known := newKeySet()
	nFiles := loadKnown(knownDir, known)
	fmt.Printf("Known set: %d files, %d functions, %d events\n", nFiles, len(known.funcs), len(known.events))

	// 2. The history list: every contract on it gets its full ABI, whatever the sample says
	src := &sourcify{cacheDir: cacheDir}
	history := readHistory(filepath.Join(root, "dev-tools", "freshenKnown", "history.csv"))
	must(resetDir(filepath.Join(knownDir, historyDir)))
	missing := []string{}
	for i, h := range history {
		entries, from := src.fullAbi(h.address), "Sourcify"
		if len(entries) == 0 {
			entries, from = src.etherscanAbi(h.address), "Etherscan"
		}
		fmt.Printf("History %d/%d: %s %s, %d entries from %s\n", i+1, len(history), h.address, h.name, len(entries), from)
		if len(entries) == 0 {
			missing = append(missing, h.address+" "+h.name)
			continue
		}
		for _, e := range entries {
			known.add(e)
		}
		writeAbi(filepath.Join(knownDir, historyDir, slug(h.name)+".json"), entries)
	}

	// 3. The sample: the signatures the known set still lacks, ranked with an equal vote per month
	funcs, events, nMonths := readSample(sampleDir, known)
	fmt.Printf("Sample: %d months, %d missing functions, %d missing events\n", nMonths, len(funcs), len(events))

	// 4. For each, take the definition from a verified contract that uses it. First down the ranking,
	// adding every one found, since a definition costs little in known.bin; then those on the most
	// contracts, which catches standards used a little on each of many contracts (smart wallets, for
	// example) and so rank low by use.
	added := []entry{}
	added = append(added, pick("functions by use", funcs, depthByUse, 0, src, known)...)
	added = append(added, pick("functions by contracts", byContracts(funcs), depthWide, perKindWide, src, known)...)
	added = append(added, pick("events by use", events, depthByUse, 0, src, known)...)
	added = append(added, pick("events by contracts", byContracts(events), depthWide, perKindWide, src, known)...)
	must(resetDir(filepath.Join(knownDir, freshDir)))
	writeAbi(filepath.Join(knownDir, freshDir, "freshened.json"), added)

	fmt.Printf("\nWrote %s (%d contracts) and %s/freshened.json (%d entries)\n", historyDir, len(history)-len(missing), freshDir, len(added))
	writeNames(root, cacheDir)
	if len(missing) > 0 {
		fmt.Println("History contracts with no verified ABI on Sourcify:")
		for _, m := range missing {
			fmt.Println("   ", m)
		}
	}
}

// ---------------------------------------------------------------- the known set

type keySet struct {
	funcs  map[string]bool // 4-byte selector
	events map[string]bool // topic0 and indexed count, as "0x...\tN"
}

func newKeySet() *keySet {
	return &keySet{funcs: map[string]bool{}, events: map[string]bool{}}
}

func (k *keySet) has(key string) bool {
	return k.funcs[key] || k.events[key]
}

func (k *keySet) add(e entry) {
	if key, isFunc, ok := keyOf(e); ok {
		if isFunc {
			k.funcs[key] = true
		} else {
			k.events[key] = true
		}
	}
}

// keyOf returns the selector of a function, or the topic and indexed count of an event
func keyOf(e entry) (key string, isFunc, ok bool) {
	typ, _ := e["type"].(string)
	if typ != "function" && typ != "event" && typ != "" {
		return "", false, false
	}
	raw, err := json.Marshal([]entry{e})
	if err != nil {
		return "", false, false
	}
	parsed, err := abi.JSON(strings.NewReader(string(raw)))
	if err != nil {
		return "", false, false
	}
	for _, m := range parsed.Methods {
		return "0x" + hex.EncodeToString(m.ID), true, true
	}
	for _, ev := range parsed.Events {
		if ev.Anonymous {
			return "", false, false
		}
		n := 0
		for _, in := range ev.Inputs {
			if in.Indexed {
				n++
			}
		}
		return ev.ID.Hex() + "\t" + strconv.Itoa(n), false, true
	}
	return "", false, false
}

func loadKnown(knownDir string, known *keySet) int {
	n := 0
	_ = filepath.WalkDir(knownDir, func(path string, d os.DirEntry, err error) error {
		if err != nil {
			return err
		}
		if d.IsDir() && (d.Name() == historyDir || d.Name() == freshDir) {
			return filepath.SkipDir
		}
		if d.IsDir() || filepath.Ext(path) != ".json" {
			return nil
		}
		var entries []entry
		if data, err := os.ReadFile(path); err == nil && json.Unmarshal(data, &entries) == nil {
			for _, e := range entries {
				known.add(e)
			}
			n++
		}
		return nil
	})
	return n
}

// ---------------------------------------------------------------- the history list

type historyItem struct {
	address string
	name    string
}

// readHistory reads lines of "address,name,why"; lines starting with # are skipped
func readHistory(path string) []historyItem {
	f, err := os.Open(path)
	must(err)
	defer f.Close()
	items := []historyItem{}
	scanner := bufio.NewScanner(f)
	for scanner.Scan() {
		line := strings.TrimSpace(scanner.Text())
		if line == "" || strings.HasPrefix(line, "#") || strings.HasPrefix(line, "address,") {
			continue
		}
		parts := strings.SplitN(line, ",", 3)
		if len(parts) < 2 {
			continue
		}
		items = append(items, historyItem{strings.ToLower(strings.TrimSpace(parts[0])), strings.TrimSpace(parts[1])})
	}
	return items
}

// ---------------------------------------------------------------- the sample

type candidate struct {
	key        string
	score      float64  // its share of each month's calls (or events), averaged over the months
	count      int      // times used in the sample
	nContracts int      // distinct contracts that used it
	contracts  []string // the most-used few, most used first, to try for a definition
	inputBytes int      // functions only: the most common input length after the selector, in bytes
}

// tally counts one kind of record (calls or events) across the months of a sample
type tally struct {
	count   map[string]int            // key -> times used
	by      map[string]map[string]int // key -> contract -> times used
	inMonth map[string]map[string]int // month -> key -> times used
	total   map[string]int            // month -> every record of the kind, known or not
}

func newTally() *tally {
	return &tally{count: map[string]int{}, by: map[string]map[string]int{}, inMonth: map[string]map[string]int{}, total: map[string]int{}}
}

// add counts one record; missing says whether the known set lacks it (only those become candidates)
func (t *tally) add(month, key, addr string, missing bool) {
	t.total[month]++
	if !missing {
		return
	}
	t.count[key]++
	if t.by[key] == nil {
		t.by[key] = map[string]int{}
	}
	t.by[key][addr]++
	if t.inMonth[month] == nil {
		t.inMonth[month] = map[string]int{}
	}
	t.inMonth[month][key]++
}

// scores gives each key an equal vote per month: its share of the month's records, averaged over
// every month that has any. A key that dominates a few months cannot outweigh one used steadily for
// years (#4148).
func (t *tally) scores() map[string]float64 {
	out := map[string]float64{}
	months := 0
	for _, n := range t.total {
		if n > 0 {
			months++
		}
	}
	for month, keys := range t.inMonth {
		for key, n := range keys {
			out[key] += float64(n) / float64(t.total[month]) / float64(months)
		}
	}
	return out
}

func readSample(sampleDir string, known *keySet) (funcs, events []candidate, nMonths int) {
	// traces.tsv: block, txIndex, error, callType, to, input[:10], input length, ...
	fn := newTally()
	lens := map[string]map[int]int{} // selector -> input length after the selector, in bytes -> times seen
	eachSampleLine(sampleDir, "traces.tsv", func(month string, f []string) {
		if len(f) < 7 {
			return
		}
		n, _ := strconv.Atoi(f[6])
		if n < 10 {
			return
		}
		sel, to := strings.ToLower(f[5]), strings.ToLower(f[4])
		missing := !known.funcs[sel]
		fn.add(month, sel, to, missing)
		if missing {
			if lens[sel] == nil {
				lens[sel] = map[int]int{}
			}
			lens[sel][(n-10)/2]++
		}
	})

	// logs.tsv: block, address, topic0, indexed count, data length
	ev := newTally()
	eachSampleLine(sampleDir, "logs.tsv", func(month string, f []string) {
		if len(f) < 4 || f[2] == "" {
			return
		}
		key, addr := strings.ToLower(f[2])+"\t"+f[3], strings.ToLower(f[1])
		ev.add(month, key, addr, !known.events[key])
	})

	funcs = rank(fn)
	for i := range funcs {
		funcs[i].inputBytes = commonLength(lens[funcs[i].key])
	}
	return funcs, rank(ev), len(sampleMonths(sampleDir))
}

// rank orders the missing keys by their equal-vote score, then by use, then by key
func rank(t *tally) []candidate {
	scores := t.scores()
	counts, by := t.count, t.by
	out := make([]candidate, 0, len(counts))
	for key, n := range counts {
		addrs := make([]string, 0, len(by[key]))
		for a := range by[key] {
			addrs = append(addrs, a)
		}
		sort.Slice(addrs, func(i, j int) bool {
			if by[key][addrs[i]] != by[key][addrs[j]] {
				return by[key][addrs[i]] > by[key][addrs[j]]
			}
			return addrs[i] < addrs[j]
		})
		nContracts := len(addrs)
		if len(addrs) > triesPerSig {
			addrs = addrs[:triesPerSig]
		}
		out = append(out, candidate{key: key, score: scores[key], count: n, nContracts: nContracts, contracts: addrs})
	}
	sort.Slice(out, func(i, j int) bool {
		if out[i].score != out[j].score {
			return out[i].score > out[j].score
		}
		if out[i].count != out[j].count {
			return out[i].count > out[j].count
		}
		return out[i].key < out[j].key
	})
	return out
}

// byContracts returns the candidates ordered by how many contracts used them, then by use
func byContracts(cands []candidate) []candidate {
	out := append([]candidate{}, cands...)
	sort.SliceStable(out, func(i, j int) bool {
		if out[i].nContracts != out[j].nContracts {
			return out[i].nContracts > out[j].nContracts
		}
		if out[i].count != out[j].count {
			return out[i].count > out[j].count
		}
		return out[i].key < out[j].key
	})
	return out
}

// pick walks the first depth candidates in the order given and keeps the definitions found in
// verified contracts, stopping early once it has limit of them (0 means no limit). Unverified
// contracts (most bots) drop out here, and so does anything an earlier pick already added.
func pick(kind string, cands []candidate, depth, limit int, src *sourcify, known *keySet) []entry {
	picked := []entry{}
	deeper := 0    // found only past the first few contracts tried
	elsewhere := 0 // found only on another verified contract (see fromElsewhere)
	if len(cands) > depth {
		cands = cands[:depth]
	}
	for i, c := range cands {
		if limit > 0 && len(picked) >= limit {
			break
		}
		if known.has(c.key) {
			continue
		}
		found := false
		for n, addr := range c.contracts {
			if e, ok := src.keyed(addr)[c.key]; ok {
				picked = append(picked, e)
				known.add(e)
				if n >= firstTries {
					deeper++
				}
				found = true
				break
			}
		}
		if !found {
			if e := src.fromElsewhere(c); e != nil {
				picked = append(picked, e)
				known.add(e)
				elsewhere++
			}
		}
		if (i+1)%100 == 0 {
			fmt.Printf("%s: checked %d of %d, added %d (Sourcify requests so far: %d)\n",
				kind, i+1, len(cands), len(picked), src.requests)
		}
	}
	fmt.Printf("%s: added %d (%d found only past the first %d contracts tried, %d only on another verified contract)\n",
		kind, len(picked), deeper, firstTries, elsewhere)
	return picked
}

// ---------------------------------------------------------------- Sourcify

type sourcify struct {
	cacheDir string
	requests int
	byKey    map[string]map[string]entry // address -> signature key -> definition
	anyKey   map[string]entry            // signature key -> a definition from any cached verified ABI
}

// fromElsewhere is the fallback when none of the contracts that use a code is verified: the same
// definition from any other verified contract already in the cache, so it asks Sourcify nothing.
// The code must match exactly; an event's key also carries its indexed count, so the layout
// matches the data, and a function must fit the input length the sample saw most for its code,
// which guards against a different function that happens to share the four-byte selector.
func (s *sourcify) fromElsewhere(c candidate) entry {
	if s.anyKey == nil {
		s.indexCache()
	}
	e, ok := s.anyKey[c.key]
	if !ok {
		return nil
	}
	if typ, _ := e["type"].(string); typ == "function" || typ == "" {
		if c.inputBytes < 0 || !guessFits(entryTypes(e), c.inputBytes) {
			return nil
		}
	}
	return e
}

// indexCache reads every cached Sourcify answer once and keeps the first definition seen for each
// key, in address order, so a rerun picks the same one
func (s *sourcify) indexCache() {
	s.anyKey = map[string]entry{}
	files, _ := filepath.Glob(filepath.Join(s.cacheDir, "0x*.json"))
	sort.Strings(files)
	for _, fn := range files {
		var resp sourcifyResponse
		data, err := os.ReadFile(fn)
		if err != nil || json.Unmarshal(data, &resp) != nil {
			continue
		}
		for _, e := range resp.Abi {
			if key, _, ok := keyOf(e); ok {
				if _, seen := s.anyKey[key]; !seen {
					s.anyKey[key] = e
				}
			}
		}
	}
	fmt.Printf("Indexed %d cached Sourcify answers: %d distinct definitions to fall back on\n", len(files), len(s.anyKey))
}

// entryTypes returns a definition's input types, tuples written out
func entryTypes(e entry) []string {
	ins, _ := e["inputs"].([]any)
	out := make([]string, 0, len(ins))
	for _, in := range ins {
		if m, ok := in.(map[string]any); ok {
			out = append(out, canonicalType(m))
		}
	}
	return out
}

// keyed returns a contract's functions and events by signature key, worked out once per address
func (s *sourcify) keyed(addr string) map[string]entry {
	if s.byKey == nil {
		s.byKey = map[string]map[string]entry{}
	}
	if m, ok := s.byKey[addr]; ok {
		return m
	}
	m := map[string]entry{}
	for _, e := range s.fullAbi(addr) {
		if key, _, ok := keyOf(e); ok {
			m[key] = e
		}
	}
	s.byKey[addr] = m
	return m
}

type sourcifyResponse struct {
	Abi         []entry `json:"abi"`
	Compilation struct {
		Name string `json:"name"` // the contract's name in its source code; absent from answers cached before #4113
	} `json:"compilation"`
	ProxyResolution struct {
		IsProxy         bool `json:"isProxy"`
		Implementations []struct {
			Address string `json:"address"`
		} `json:"implementations"`
	} `json:"proxyResolution"`
}

// fullAbi returns a contract's ABI from Sourcify, plus its implementations' ABIs if it is a proxy
func (s *sourcify) fullAbi(addr string) []entry {
	resp := s.get(addr)
	entries := append([]entry{}, resp.Abi...)
	if resp.ProxyResolution.IsProxy {
		for _, impl := range resp.ProxyResolution.Implementations {
			entries = append(entries, s.get(strings.ToLower(impl.Address)).Abi...)
		}
	}
	return dedupe(entries)
}

// get fetches one contract, remembering every answer (a 404 too) in the cache folder
func (s *sourcify) get(addr string) sourcifyResponse {
	var resp sourcifyResponse
	cacheFn := filepath.Join(s.cacheDir, addr+".json")
	if data, err := os.ReadFile(cacheFn); err == nil {
		_ = json.Unmarshal(data, &resp)
		return resp
	}

	body := []byte("{}")
	for attempt := 0; attempt < 4; attempt++ {
		time.Sleep(askEvery) // at most one request a second, to be gentle with Sourcify
		s.requests++
		req, _ := http.NewRequest("GET", sourcifyURL+addr+"?fields=abi,proxyResolution,compilation", nil)
		req.Header.Set("User-Agent", "trueblocks-freshenKnown")
		r, err := http.DefaultClient.Do(req)
		if err != nil {
			time.Sleep(5 * time.Second)
			continue
		}
		data, _ := io.ReadAll(r.Body)
		r.Body.Close()
		if r.StatusCode == http.StatusTooManyRequests || r.StatusCode >= 500 {
			time.Sleep(time.Duration(5*(attempt+1)) * time.Second)
			continue
		}
		if r.StatusCode == http.StatusOK {
			body = data
		}
		break
	}
	must(os.WriteFile(cacheFn, body, 0644))
	_ = json.Unmarshal(body, &resp)
	return resp
}

// etherscanCached is what an Etherscan answer is cached as. Files cached before #4113 hold only
// the ABI, as a bare array; readEtherscan reads both forms.
type etherscanCached struct {
	Abi  []entry `json:"abi"`
	Name string  `json:"name"`
}

func readEtherscan(cacheFn string) (etherscanCached, bool) {
	var cached etherscanCached
	data, err := os.ReadFile(cacheFn)
	if err != nil {
		return cached, false
	}
	if json.Unmarshal(data, &cached) != nil {
		_ = json.Unmarshal(data, &cached.Abi)
	}
	return cached, true
}

// etherscanAbi fetches a contract's ABI from Etherscan, for history contracts Sourcify lacks.
// getsourcecode returns the ABI and the contract's source-code name in one request. The API key
// is the one chifra is configured with. Answers are cached like Sourcify's.
func (s *sourcify) etherscanAbi(addr string) []entry {
	cacheFn := filepath.Join(s.cacheDir, "etherscan-"+addr+".json")
	if cached, ok := readEtherscan(cacheFn); ok {
		return cached.Abi
	}

	key := config.GetKey("etherscan").ApiKey
	if key == "" {
		fmt.Println("    no Etherscan key in chifra's config; skipping", addr)
		return nil
	}
	url := "https://api.etherscan.io/v2/api?chainid=1&module=contract&action=getsourcecode&address=" + addr + "&apikey=" + key
	var cached etherscanCached
	for attempt := 0; attempt < 3; attempt++ {
		time.Sleep(300 * time.Millisecond)
		r, err := http.Get(url)
		if err != nil {
			time.Sleep(3 * time.Second)
			continue
		}
		data, _ := io.ReadAll(r.Body)
		r.Body.Close()
		var resp struct {
			Status string          `json:"status"`
			Result json.RawMessage `json:"result"`
		}
		if json.Unmarshal(data, &resp) != nil {
			time.Sleep(3 * time.Second)
			continue
		}
		if resp.Status != "1" {
			// on failure the result is a message, such as a rate-limit notice
			var msg string
			_ = json.Unmarshal(resp.Result, &msg)
			if strings.Contains(strings.ToLower(msg), "rate limit") {
				time.Sleep(3 * time.Second)
				continue
			}
			break
		}
		var results []struct {
			Abi          string `json:"ABI"`
			ContractName string `json:"ContractName"`
		}
		if json.Unmarshal(resp.Result, &results) == nil && len(results) > 0 {
			// an unverified contract answers with the text "Contract source code not verified"
			if json.Unmarshal([]byte(results[0].Abi), &cached.Abi) != nil {
				cached.Abi = nil
			}
			if len(cached.Abi) > 0 {
				cached.Name = results[0].ContractName
			}
		}
		break
	}
	data, _ := json.Marshal(cached)
	must(os.WriteFile(cacheFn, data, 0644))
	return cached.Abi
}

// ---------------------------------------------------------------- writing

func dedupe(entries []entry) []entry {
	seen := map[string]bool{}
	out := []entry{}
	for _, e := range entries {
		key, _, ok := keyOf(e)
		if !ok {
			raw, _ := json.Marshal(e)
			key = string(raw)
		}
		if !seen[key] {
			seen[key] = true
			out = append(out, e)
		}
	}
	return out
}

// writeAbi writes entries sorted by type, then name, then selector, so reruns diff cleanly
func writeAbi(path string, entries []entry) {
	sorted := dedupe(entries)
	keys := make(map[int]string, len(sorted))
	for i, e := range sorted {
		typ, _ := e["type"].(string)
		name, _ := e["name"].(string)
		key, _, _ := keyOf(e)
		keys[i] = typ + "\t" + name + "\t" + key
	}
	idx := make([]int, len(sorted))
	for i := range idx {
		idx[i] = i
	}
	sort.SliceStable(idx, func(a, b int) bool { return keys[idx[a]] < keys[idx[b]] })
	ordered := make([]entry, len(sorted))
	for i, j := range idx {
		ordered[i] = sorted[j]
	}
	sorted = ordered
	data, err := json.MarshalIndent(sorted, "", "  ")
	must(err)
	must(os.WriteFile(path, append(data, '\n'), 0644))
}

func resetDir(dir string) error {
	if err := os.RemoveAll(dir); err != nil {
		return err
	}
	return os.MkdirAll(dir, 0755)
}

// ---------------------------------------------------------------- small helpers

var nonAlnum = regexp.MustCompile(`[^a-z0-9]+`)

func slug(name string) string {
	return strings.Trim(nonAlnum.ReplaceAllString(strings.ToLower(name), "-"), "-")
}

func eachLine(path string, fn func([]string)) {
	f, err := os.Open(path)
	must(err)
	defer f.Close()
	scanner := bufio.NewScanner(f)
	scanner.Buffer(make([]byte, 1024*1024), 16*1024*1024)
	for scanner.Scan() {
		fn(strings.Split(scanner.Text(), "\t"))
	}
	must(scanner.Err())
}

func repoRoot() string {
	dir, err := os.Getwd()
	must(err)
	for {
		if info, err := os.Stat(filepath.Join(dir, "src", "other", "install", "abis")); err == nil && info.IsDir() {
			return dir
		}
		parent := filepath.Dir(dir)
		if parent == dir {
			fmt.Println("run freshenKnown from inside the trueblocks-core repo")
			os.Exit(1)
		}
		dir = parent
	}
}

func must(err error) {
	if err != nil {
		fmt.Println("error:", err)
		os.Exit(1)
	}
}
