package main

import (
	"encoding/json"
	"os"
	"path/filepath"
	"strings"
	"testing"

	"github.com/ethereum/go-ethereum/accounts/abi"
)

// loadAll reads every ABI file of the known set, failing on any that does not parse
func loadAll(t *testing.T) (funcs map[string]bool, events map[string]bool) {
	t.Helper()
	knownDir := filepath.Join(repoRoot(), "src", "other", "install", "abis")
	funcs, events = map[string]bool{}, map[string]bool{}
	nFiles := 0
	err := filepath.WalkDir(knownDir, func(path string, d os.DirEntry, err error) error {
		if err != nil || d.IsDir() || filepath.Ext(path) != ".json" {
			return err
		}
		data, err := os.ReadFile(path)
		if err != nil {
			return err
		}
		parsed, err := abi.JSON(strings.NewReader(string(data)))
		if err != nil {
			t.Errorf("%s does not parse: %v", path, err)
			return nil
		}
		var raw []map[string]any
		if err := json.Unmarshal(data, &raw); err != nil {
			t.Errorf("%s is not a JSON list: %v", path, err)
			return nil
		}
		for _, m := range parsed.Methods {
			funcs[m.Sig] = true
		}
		// one parsed event per name, so read every entry to keep each indexed variant
		for _, e := range raw {
			if e["type"] != "event" {
				continue
			}
			one, _ := json.Marshal([]map[string]any{e})
			p, err := abi.JSON(strings.NewReader(string(one)))
			if err != nil {
				continue
			}
			for _, ev := range p.Events {
				n := 0
				for _, in := range ev.Inputs {
					if in.Indexed {
						n++
					}
				}
				events[ev.Sig+" "+string(rune('0'+n))] = true
			}
		}
		nFiles++
		return nil
	})
	if err != nil {
		t.Fatal(err)
	}
	if nFiles == 0 {
		t.Fatal("no known ABI files found")
	}
	return funcs, events
}

func Test_KnownSet_RequiredDefinitions(t *testing.T) {
	funcs, events := loadAll(t)

	// what chifra calls by itself (pricing and the Unchained index)
	for _, sig := range []string{
		"peek()",                          // Maker medianizer, prices before Uniswap V2
		"getPair(address,address)",        // Uniswap V2 factory
		"getReserves()",                   // Uniswap V2 pair
		"manifestHashMap(address,string)", // Unchained index
	} {
		if !funcs[sig] {
			t.Errorf("missing function %s", sig)
		}
	}

	// every indexed variant of the token events, so decoding needs no hard-coded fallback
	for _, ev := range []string{
		"Transfer(address,address,uint256) 0",
		"Transfer(address,address,uint256) 1",
		"Transfer(address,address,uint256) 2",
		"Transfer(address,address,uint256) 3",
		"Approval(address,address,uint256) 0",
		"Approval(address,address,uint256) 1",
		"Approval(address,address,uint256) 2",
		"Approval(address,address,uint256) 3",
	} {
		if !events[ev] {
			t.Errorf("missing event %s indexed", ev)
		}
	}
}
