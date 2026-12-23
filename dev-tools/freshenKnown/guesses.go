package main

// The guesses step: signatures for the four-bytes and event topics in the sample that no known
// definition covers. It crosses names with the type lists the known set actually uses, keeps a
// signature only if its hash is one of those codes and it fits the data seen for the code, and
// writes them to abis/guesses/guesses.tsv. It reads the sample and the known set; it asks no
// service and changes nothing else.

import (
	"encoding/hex"
	"encoding/json"
	"fmt"
	"os"
	"path/filepath"
	"sort"
	"strconv"
	"strings"

	"github.com/ethereum/go-ethereum/crypto"
)

const guessesFile = "guesses/guesses.tsv"

// guessDef is one known or fetched definition, reduced to what the guesses step needs
type guessDef struct {
	kind, code, name string
	types            []string
}

func runGuesses(sampleDir string) {
	root := repoRoot()
	abisDir := filepath.Join(root, "src", "other", "install", "abis")

	// 1. The known set: what is already decoded, and which type lists it uses
	knownFuncs, knownEvents := map[string]bool{}, map[string]bool{}
	var defs []guessDef
	files, _ := filepath.Glob(filepath.Join(abisDir, "known-*", "*.json"))
	for _, f := range files {
		for _, d := range readGuessDefs(f) {
			defs = append(defs, d)
			if d.kind == "function" {
				knownFuncs[d.code] = true
			} else {
				knownEvents[d.code] = true
			}
		}
	}

	// 2. Names: the repo's name lists, the known set, and every verified ABI fetched for the sample
	fnames, enames := map[string]bool{}, map[string]bool{}
	readNames(filepath.Join(abisDir, "known-000", "uniq_funcs.tab"), fnames)
	readNames(filepath.Join(abisDir, "known-000", "uniq_events.tab"), enames)
	fetched, _ := filepath.Glob(filepath.Join(sampleDir, "sourcify", "*"))
	for _, f := range fetched {
		defs2 := readGuessDefs(f)
		for _, d := range defs2 {
			addName(d, fnames, enames)
		}
	}
	for _, d := range defs {
		addName(d, fnames, enames)
	}

	// 3. The sample: how often each code is seen, and the lengths of its data
	selCount, selLens := map[string]int{}, map[string]map[int]int{}
	eachSampleLine(sampleDir, "traces.tsv", func(_ string, f []string) {
		// block, txIndex, error, callType, to, input[:10], input length, ...
		if len(f) < 7 || len(f[5]) != 10 {
			return
		}
		sel := strings.ToLower(f[5])
		n, err := strconv.Atoi(f[6])
		if err != nil {
			return
		}
		selCount[sel]++
		if selLens[sel] == nil {
			selLens[sel] = map[int]int{}
		}
		selLens[sel][(n-10)/2]++
	})
	topCount, topShapes := map[string]int{}, map[string]map[[2]int]bool{}
	eachSampleLine(sampleDir, "logs.tsv", func(_ string, f []string) {
		// block, address, topic0, indexed-topic count, data length
		if len(f) < 5 || len(f[2]) != 66 {
			return
		}
		t := strings.ToLower(f[2])
		ix, err1 := strconv.Atoi(f[3])
		n, err2 := strconv.Atoi(f[4])
		if err1 != nil || err2 != nil {
			return
		}
		topCount[t]++
		if topShapes[t] == nil {
			topShapes[t] = map[[2]int]bool{}
		}
		topShapes[t][[2]int{ix, (n - 2) / 2}] = true
	})

	// 4. Type lists, most used first, by how often the sample uses the known definitions with them
	fWeight, eWeight := map[string]int{}, map[string]int{}
	seen := map[string]bool{}
	for _, d := range defs {
		key := strings.Join(d.types, ",")
		if seen[d.kind+d.code+key] {
			continue
		}
		seen[d.kind+d.code+key] = true
		if d.kind == "function" {
			fWeight[key] += selCount[d.code]
		} else {
			eWeight[key] += topCount[d.code]
		}
	}
	fLists, eLists := usedLists(fWeight), usedLists(eWeight)
	fmt.Printf("Names: %d function, %d event. Type lists in use: %d function, %d event\n", len(fnames), len(enames), len(fLists), len(eLists))

	// 5. The search: keep a signature if it hashes to a code seen and not known, and fits its data
	type guess struct {
		kind, code, sig string
		seen            int
	}
	var out []guess
	for name := range fnames {
		for _, list := range fLists {
			sig := name + "(" + list + ")"
			code := "0x" + hex.EncodeToString(crypto.Keccak256([]byte(sig))[:4])
			if knownFuncs[code] || selCount[code] == 0 {
				continue
			}
			if guessFits(splitTypes(list), commonLength(selLens[code])) {
				out = append(out, guess{"function", code, sig, selCount[code]})
			}
		}
	}
	for name := range enames {
		for _, list := range eLists {
			sig := name + "(" + list + ")"
			code := "0x" + hex.EncodeToString(crypto.Keccak256([]byte(sig)))
			if knownEvents[code] || topCount[code] == 0 {
				continue
			}
			types := splitTypes(list)
			for shape := range topShapes[code] {
				if eventFits(types, shape[0], shape[1]) {
					out = append(out, guess{"event", code, sig, topCount[code]})
					break
				}
			}
		}
	}
	sort.Slice(out, func(i, j int) bool {
		if out[i].kind != out[j].kind {
			return out[i].kind == "function"
		}
		if out[i].code != out[j].code {
			return out[i].code < out[j].code
		}
		return out[i].sig < out[j].sig
	})

	// 6. Write the file
	path := filepath.Join(abisDir, guessesFile)
	must(os.MkdirAll(filepath.Dir(path), 0755))
	var sb strings.Builder
	sb.WriteString("# Signatures for four-bytes and event topics that no known definition covers, made by\n")
	sb.WriteString("# freshenKnown guesses: names crossed with the type lists the known set uses, kept only\n")
	sb.WriteString("# when the hash is a code seen in the sample and the signature fits the data seen for it.\n")
	sb.WriteString("# Columns: kind, code, signature, times the sample saw the code.\n")
	nFuncs, nEvents, funcSeen, eventSeen := 0, 0, 0, 0
	counted := map[string]bool{}
	for _, g := range out {
		fmt.Fprintf(&sb, "%s\t%s\t%s\t%d\n", g.kind, g.code, g.sig, g.seen)
		if g.kind == "function" {
			nFuncs++
		} else {
			nEvents++
		}
		if !counted[g.code] {
			counted[g.code] = true
			if g.kind == "function" {
				funcSeen += g.seen
			} else {
				eventSeen += g.seen
			}
		}
	}
	must(os.WriteFile(path, []byte(sb.String()), 0644))

	totalCalls, totalLogs := 0, 0
	for _, n := range selCount {
		totalCalls += n
	}
	for _, n := range topCount {
		totalLogs += n
	}
	fmt.Printf("Wrote %s: %d function and %d event guesses, %d bytes\n", guessesFile, nFuncs, nEvents, len(sb.String()))
	fmt.Printf("They cover %.2f%% of the sample's calls and %.2f%% of its logs\n",
		100*float64(funcSeen)/float64(max(totalCalls, 1)), 100*float64(eventSeen)/float64(max(totalLogs, 1)))
}

func addName(d guessDef, fnames, enames map[string]bool) {
	if d.kind == "function" {
		fnames[d.name] = true
	} else {
		enames[d.name] = true
	}
}

// readNames reads a name list: one name per line, the last tab-separated field
func readNames(path string, names map[string]bool) {
	eachLine(path, func(f []string) {
		if n := strings.TrimSpace(f[len(f)-1]); n != "" {
			names[n] = true
		}
	})
}

// usedLists returns the type lists in order of use, dropping those never used
func usedLists(weight map[string]int) []string {
	lists := []string{}
	for k, n := range weight {
		if n > 0 {
			lists = append(lists, k)
		}
	}
	sort.Slice(lists, func(i, j int) bool {
		if weight[lists[i]] != weight[lists[j]] {
			return weight[lists[i]] > weight[lists[j]]
		}
		return lists[i] < lists[j]
	})
	return lists
}

// commonLength is the data length (bytes after the four-byte) seen most often for a code
func commonLength(lens map[int]int) int {
	best, bestN := -1, -1
	for l, n := range lens {
		if n > bestN || (n == bestN && l < best) {
			best, bestN = l, n
		}
	}
	return best
}

// readGuessDefs reads an ABI file (a plain list, or a response wrapping one) into definitions
func readGuessDefs(path string) []guessDef {
	b, err := os.ReadFile(path)
	if err != nil {
		return nil
	}
	var items []map[string]any
	if json.Unmarshal(b, &items) != nil {
		var wrapped map[string]any
		if json.Unmarshal(b, &wrapped) != nil {
			return nil
		}
		for _, key := range []string{"abi", "result"} {
			raw, ok := wrapped[key]
			if !ok {
				continue
			}
			bb, _ := json.Marshal(raw)
			if s, ok := raw.(string); ok {
				bb = []byte(s)
			}
			_ = json.Unmarshal(bb, &items)
		}
	}
	var out []guessDef
	for _, it := range items {
		kind, _ := it["type"].(string)
		name, _ := it["name"].(string)
		if (kind != "function" && kind != "event") || name == "" {
			continue
		}
		d := guessDef{kind: kind, name: name}
		ins, _ := it["inputs"].([]any)
		for _, in := range ins {
			if m, ok := in.(map[string]any); ok {
				d.types = append(d.types, canonicalType(m))
			}
		}
		h := crypto.Keccak256([]byte(name + "(" + strings.Join(d.types, ",") + ")"))
		if kind == "function" {
			d.code = "0x" + hex.EncodeToString(h[:4])
		} else {
			d.code = "0x" + hex.EncodeToString(h)
		}
		out = append(out, d)
	}
	return out
}

// canonicalType writes a parameter's type as a signature does: tuples as (a,b), keeping array suffixes
func canonicalType(p map[string]any) string {
	t, _ := p["type"].(string)
	if !strings.HasPrefix(t, "tuple") {
		return t
	}
	comps, _ := p["components"].([]any)
	parts := []string{}
	for _, c := range comps {
		if m, ok := c.(map[string]any); ok {
			parts = append(parts, canonicalType(m))
		}
	}
	return "(" + strings.Join(parts, ",") + ")" + strings.TrimPrefix(t, "tuple")
}

// ---------------------------------------------------------------- shapes

// splitTypes splits a type list on its top-level commas
func splitTypes(s string) []string {
	if s == "" {
		return nil
	}
	var out []string
	depth, start := 0, 0
	for i, c := range s {
		switch c {
		case '(':
			depth++
		case ')':
			depth--
		case ',':
			if depth == 0 {
				out = append(out, s[start:i])
				start = i + 1
			}
		}
	}
	return append(out, s[start:])
}

// typeSlots is how many 32-byte head slots a type takes, and whether it is dynamic
func typeSlots(t string) (int, bool) {
	if strings.HasSuffix(t, "]") {
		i := strings.LastIndex(t, "[")
		inner, n := t[:i], t[i+1:len(t)-1]
		if n == "" {
			return 1, true
		}
		k, err := strconv.Atoi(n)
		if err != nil {
			return 1, true
		}
		s, dyn := typeSlots(inner)
		if dyn {
			return 1, true
		}
		return k * s, false
	}
	if strings.HasPrefix(t, "(") {
		total, dyn := 0, false
		for _, p := range splitTypes(t[1 : len(t)-1]) {
			s, d := typeSlots(p)
			total += s
			dyn = dyn || d
		}
		if dyn {
			return 1, true
		}
		return total, false
	}
	if t == "bytes" || t == "string" {
		return 1, true
	}
	return 1, false
}

// guessFits says whether n bytes of data can hold the types: exactly their slots when all are
// fixed-size, at least their slots plus one length slot per variable-size part otherwise
func guessFits(types []string, n int) bool {
	if n < 0 || n%32 != 0 {
		return false
	}
	head, dyn := 0, 0
	for _, t := range types {
		s, d := typeSlots(t)
		head += s
		if d {
			dyn++
		}
	}
	if dyn == 0 {
		return n == 32*head
	}
	return n >= 32*(head+dyn)
}

// eventFits says whether some choice of nIndexed inputs leaves the rest fitting n bytes of data
func eventFits(types []string, nIndexed, n int) bool {
	if nIndexed > len(types) {
		return false
	}
	var try func(i, left int, rest []string) bool
	try = func(i, left int, rest []string) bool {
		if i == len(types) {
			return left == 0 && guessFits(rest, n)
		}
		if left > 0 && try(i+1, left-1, rest) {
			return true
		}
		return try(i+1, left, append(append([]string{}, rest...), types[i]))
	}
	return try(0, nIndexed, nil)
}
