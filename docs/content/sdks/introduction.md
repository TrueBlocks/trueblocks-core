---
title: "SDKs"
description: "We've generated a few SDKs for your use"
lead: ""
draft: false
url: "/sdks/introduction"
menu: 
  sdks:
    parent: introduction
weight: 1000
toc: true
---

TrueBlocks has one SDK, written in Go. It does not need the API server: it calls `chifra` directly, so the
data is in memory ready for use, with no conversion to JSON and back. That makes it as fast as it can be.

From any other language, run [chifra daemon](/chifra/admin/#chifra-daemon) and send requests to its API.

The Go SDK is here: [GoLang SDK](/sdks/go-sdk/). (The Python and TypeScript SDKs were removed after v6.9.0.)

Here's the [SDKs repo](https://github.com/TrueBlocks/trueblocks-core/blob/master/sdk/README.md).
