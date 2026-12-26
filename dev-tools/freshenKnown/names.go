package main

import (
	"encoding/json"
	"fmt"
	"os"
	"path/filepath"
	"sort"
	"strconv"
	"strings"
)

// Contract names (#4113). Sourcify and Etherscan both return the name a verified contract has in
// its source code, in the same answer as its ABI. writeNames collects them from the cached
// answers into names/names.tsv for review. It asks no service, and it changes nothing in the
// names database: whatever is worth keeping goes into names.tab by hand, after review.
//
// Answers cached before #4113 carry no name. Only contracts fetched since then show up here.

type nameRow struct {
	address  string
	name     string // the contract's own source-code name
	from     string // Sourcify or Etherscan
	isProxy  bool
	implName string // for a proxy, the source-code name of its (first) implementation
}

func runNames(sampleDir string) {
	writeNames(repoRoot(), filepath.Join(sampleDir, "sourcify"))
}

func writeNames(root, cacheDir string) {
	rows := map[string]*nameRow{}

	// Sourcify answers: 0x<address>.json
	sourcifyFiles, _ := filepath.Glob(filepath.Join(cacheDir, "0x*.json"))
	answers := map[string]sourcifyResponse{}
	implOf := map[string]string{}
	for _, fn := range sourcifyFiles {
		var resp sourcifyResponse
		data, err := os.ReadFile(fn)
		if err != nil || json.Unmarshal(data, &resp) != nil {
			continue
		}
		addr := strings.TrimSuffix(filepath.Base(fn), ".json")
		answers[addr] = resp
		if resp.ProxyResolution.IsProxy && len(resp.ProxyResolution.Implementations) > 0 {
			implOf[addr] = strings.ToLower(resp.ProxyResolution.Implementations[0].Address)
		}
	}
	for addr, resp := range answers {
		row := &nameRow{address: addr, name: resp.Compilation.Name, from: "Sourcify", isProxy: resp.ProxyResolution.IsProxy}
		if impl, ok := implOf[addr]; ok {
			row.implName = answers[impl].Compilation.Name
		}
		if row.name != "" || row.implName != "" {
			rows[addr] = row
		}
	}

	// Etherscan answers: etherscan-0x<address>.json, asked only where Sourcify had nothing
	etherscanFiles, _ := filepath.Glob(filepath.Join(cacheDir, "etherscan-0x*.json"))
	for _, fn := range etherscanFiles {
		cached, ok := readEtherscan(fn)
		if !ok || cached.Name == "" {
			continue
		}
		addr := strings.TrimSuffix(strings.TrimPrefix(filepath.Base(fn), "etherscan-"), ".json")
		if _, have := rows[addr]; !have {
			rows[addr] = &nameRow{address: addr, name: cached.Name, from: "Etherscan"}
		}
	}

	// How many contracts share each name: a name on many contracts (GnosisSafeProxy, for
	// example) names the plumbing, not the contract.
	shared := map[string]int{}
	for _, row := range rows {
		if row.name != "" {
			shared[row.name]++
		}
	}

	// What names.tab says today, for comparison
	current := map[string][2]string{}
	eachLine(filepath.Join(root, "src", "other", "install", "names", "names.tab"), func(fields []string) {
		if len(fields) > 2 && strings.HasPrefix(fields[1], "0x") {
			current[strings.ToLower(fields[1])] = [2]string{fields[0], fields[2]}
		}
	})

	addrs := make([]string, 0, len(rows))
	for addr := range rows {
		addrs = append(addrs, addr)
	}
	sort.Strings(addrs)

	path := filepath.Join(root, "dev-tools", "freshenKnown", namesFile)
	must(os.MkdirAll(filepath.Dir(path), 0755))
	var sb strings.Builder
	sb.WriteString("address\tname\tfrom\tshared\tisProxy\timplementationName\tcurrentTags\tcurrentName\n")
	for _, addr := range addrs {
		row := rows[addr]
		cur := current[addr]
		sb.WriteString(strings.Join([]string{
			row.address, row.name, row.from, strconv.Itoa(shared[row.name]),
			strconv.FormatBool(row.isProxy), row.implName, cur[0], cur[1],
		}, "\t") + "\n")
	}
	must(os.WriteFile(path, []byte(sb.String()), 0644))
	fmt.Printf("Wrote %s: %d contracts with a source-code name (only answers fetched since #4113 carry one)\n", namesFile, len(rows))
}
