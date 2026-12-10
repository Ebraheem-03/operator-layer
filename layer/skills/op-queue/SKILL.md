---
name: op-queue
description: Show the operator layer's decision queue for this product, with what is open and what came back. Use when the user asks what is waiting on them, or before picking up work that needed a decision.
---

# Show the decision queue

```sh
"$OP_HOME/bin/op" queue "$OP_PRODUCT"
```

Columns: product, id, status (open, approved, rejected, answered, used), kind (approval or question), first line.
To read one item in full: `cat "$OP_HOME/products/$OP_PRODUCT/queue/<id>.md"`.
Agents never answer queue items themselves; only a human does, with `op answer` or a GitHub issue comment.
