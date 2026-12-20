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
	perKind     = 500 // functions to add, and events to add, ranked by how often they are used
	perKindWide = 100 // more of each, ranked by how many contracts use them (see pick)
	triesPerSig = 10  // contracts to try for each missing signature, most used first; the rest are asked
	firstTries  = 3   // about only when this many fail (counted in the progress report)
	sourcifyURL = "https://sourcify.dev/server/v2/contract/1/"
	historyDir  = "known-020" // one file per contract on the history list
	freshDir    = "known-025" // the most-used signatures the rest of the set lacks
)

// entry is one item of an ABI file, kept whole so names and outputs survive
type entry map[string]any

func main() {
	if len(os.Args) == 3 && os.Args[1] == "guesses" {
		runGuesses(os.Args[2])
		return
	}
	if len(os.Args) != 2 {
		fmt.Println("usage: freshenKnown <sample-folder>")
		fmt.Println("       freshenKnown guesses <sample-folder>")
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

	// 3. The sample: the signatures the known set still lacks, most used first
	funcs, events := readSample(sampleDir, known)
	fmt.Printf("Sample: %d missing functions, %d missing events\n", len(funcs), len(events))

	// 4. For each, take the definition from a verified contract that uses it. First the most used,
	// which names the most activity; then those on the most contracts, which catches standards that
	// are used a little on each of many contracts (smart wallets, for example) and so rank low by use.
	added := []entry{}
	added = append(added, pick("functions by use", funcs, perKind, src, known)...)
	added = append(added, pick("functions by contracts", byContracts(funcs), perKindWide, src, known)...)
	added = append(added, pick("events by use", events, perKind, src, known)...)
	added = append(added, pick("events by contracts", byContracts(events), perKindWide, src, known)...)
	must(resetDir(filepath.Join(knownDir, freshDir)))
	writeAbi(filepath.Join(knownDir, freshDir, "freshened.json"), added)

	fmt.Printf("\nWrote %s (%d contracts) and %s/freshened.json (%d entries)\n", historyDir, len(history)-len(missing), freshDir, len(added))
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
	count      int      // times used in the sample
	nContracts int      // distinct contracts that used it
	contracts  []string // the most-used few, most used first, to try for a definition
}

func readSample(sampleDir string, known *keySet) (funcs, events []candidate) {
	// traces.tsv: block, txIndex, error, callType, to, input[:10], input length, output, output length
	fCount, fBy := map[string]int{}, map[string]map[string]int{}
	eachLine(filepath.Join(sampleDir, "traces.tsv"), func(f []string) {
		if len(f) < 9 {
			return
		}
		if n, _ := strconv.Atoi(f[6]); n < 10 {
			return
		}
		sel, to := strings.ToLower(f[5]), strings.ToLower(f[4])
		if known.funcs[sel] {
			return
		}
		fCount[sel]++
		if fBy[sel] == nil {
			fBy[sel] = map[string]int{}
		}
		fBy[sel][to]++
	})

	// logs.tsv: block, address, topic0, indexed count, data length
	eCount, eBy := map[string]int{}, map[string]map[string]int{}
	eachLine(filepath.Join(sampleDir, "logs.tsv"), func(f []string) {
		if len(f) < 4 || f[2] == "" {
			return
		}
		key, addr := strings.ToLower(f[2])+"\t"+f[3], strings.ToLower(f[1])
		if known.events[key] {
			return
		}
		eCount[key]++
		if eBy[key] == nil {
			eBy[key] = map[string]int{}
		}
		eBy[key][addr]++
	})

	return rank(fCount, fBy), rank(eCount, eBy)
}

func rank(counts map[string]int, by map[string]map[string]int) []candidate {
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
		out = append(out, candidate{key, n, nContracts, addrs})
	}
	sort.Slice(out, func(i, j int) bool {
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

// pick walks the candidates in the order given and keeps the definitions found in verified
// contracts, until it has limit of them. Unverified contracts (most bots) drop out here, and so
// does anything an earlier pick already added.
func pick(kind string, cands []candidate, limit int, src *sourcify, known *keySet) []entry {
	picked := []entry{}
	deeper := 0 // found only past the first few contracts tried
	for i, c := range cands {
		if len(picked) >= limit {
			break
		}
		if known.has(c.key) {
			continue
		}
		for n, addr := range c.contracts {
			if e, ok := src.keyed(addr)[c.key]; ok {
				picked = append(picked, e)
				known.add(e)
				if n >= firstTries {
					deeper++
				}
				break
			}
		}
		if (i+1)%25 == 0 {
			fmt.Printf("%s: checked %d of %d, added %d of %d (Sourcify requests so far: %d)\n",
				kind, i+1, len(cands), len(picked), limit, src.requests)
		}
	}
	fmt.Printf("%s: added %d (%d found only past the first %d contracts tried)\n", kind, len(picked), deeper, firstTries)
	return picked
}

// ---------------------------------------------------------------- Sourcify

type sourcify struct {
	cacheDir string
	requests int
	byKey    map[string]map[string]entry // address -> signature key -> definition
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
	Abi             []entry `json:"abi"`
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
		time.Sleep(250 * time.Millisecond)
		s.requests++
		req, _ := http.NewRequest("GET", sourcifyURL+addr+"?fields=abi,proxyResolution", nil)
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

// etherscanAbi fetches a contract's ABI from Etherscan, for history contracts Sourcify lacks.
// The API key is the one chifra is configured with. Answers are cached like Sourcify's.
func (s *sourcify) etherscanAbi(addr string) []entry {
	cacheFn := filepath.Join(s.cacheDir, "etherscan-"+addr+".json")
	if data, err := os.ReadFile(cacheFn); err == nil {
		var entries []entry
		_ = json.Unmarshal(data, &entries)
		return entries
	}

	key := config.GetKey("etherscan").ApiKey
	if key == "" {
		fmt.Println("    no Etherscan key in chifra's config; skipping", addr)
		return nil
	}
	url := "https://api.etherscan.io/v2/api?chainid=1&module=contract&action=getabi&address=" + addr + "&apikey=" + key
	abiText := "[]"
	for attempt := 0; attempt < 3; attempt++ {
		time.Sleep(300 * time.Millisecond)
		r, err := http.Get(url)
		if err != nil {
			time.Sleep(3 * time.Second)
			continue
		}
		var resp struct {
			Status string `json:"status"`
			Result string `json:"result"`
		}
		err = json.NewDecoder(r.Body).Decode(&resp)
		r.Body.Close()
		if err != nil || (resp.Status != "1" && strings.Contains(strings.ToLower(resp.Result), "rate limit")) {
			time.Sleep(3 * time.Second)
			continue
		}
		if resp.Status == "1" {
			abiText = resp.Result
		}
		break
	}
	var entries []entry
	if json.Unmarshal([]byte(abiText), &entries) != nil {
		entries = nil
	}
	data, _ := json.Marshal(entries)
	must(os.WriteFile(cacheFn, data, 0644))
	return entries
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
