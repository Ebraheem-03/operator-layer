---
name: op-ask
description: File a question for a human in the operator layer's decision queue, then carry on with other work. Use when a choice is the human's to make (scope, naming, anything hard to undo) instead of guessing or stopping.
---

# Ask a human through the decision queue

1. Write the question so it can be answered in one line from a phone: give the options and say which one you would pick and why.
2. File it:
   ```sh
   "$OP_HOME/bin/op" ask "$OP_PRODUCT" "<question>"
   ```
   It prints the item id, for example Q0007.
3. Tell the user the id, then move on to work that doesn't depend on the answer. Don't wait or poll.
   The answer shows up in the next session's start-up context.
