---
name: op-progress
description: Add a line to the operator layer's progress ledger for this product. Use when a piece of work is finished, a decision is made, or you stop partway, so the next session knows where things stand.
---

# Record progress

The Stop hook already logs branch and commit after every turn. Use this for what a log can't see:
what got done, what's half done, and what comes next.

```sh
"$OP_HOME/bin/op" note "$OP_PRODUCT" "<one line: done X; next Y; blocked on Z>"
```

One line, plain words, no secrets. Write it before ending a session that left work half done.
