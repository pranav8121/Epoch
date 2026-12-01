# Stage MongoDB

Read access to the stage Mongo, for the same reason as `stage-db.md`: questions
about what the data actually looks like, which the code cannot answer.

## Setup

Credentials in `~/.epoch/env`, never `config.json`. Either a full URI:

```bash
export EPOCH_MONGO_URI='mongodb://readonly_user:PASS@127.0.0.1:27018/?authSource=admin'
```

or the parts, which the script assembles:

```bash
export EPOCH_MONGO_HOST=127.0.0.1
export EPOCH_MONGO_PORT=27018
export EPOCH_MONGO_USER=readonly_user
export EPOCH_MONGO_PASS=...
export EPOCH_MONGO_AUTHDB=admin
export EPOCH_MONGO_DB=los          # optional default database
chmod 600 ~/.epoch/env
```

Requires `mongosh` — `brew install mongosh`.

Behind a tunnel, use `127.0.0.1` and the forwarded port. The script checks the
port is listening and opens the tunnel itself when `EPOCH_TUNNEL_SSH` is set.

## The account can write. The script will not.

This stage account has full privileges — the database will not stop a write, so
the script does. Any `--eval` containing a write method call is refused before
mongosh is invoked:

`insertOne` `insertMany` `updateOne` `updateMany` `replaceOne` `save`
`deleteOne` `deleteMany` `remove` `findOneAndUpdate` `findOneAndDelete`
`findAndModify` `bulkWrite` `drop` `dropDatabase` `createIndex`
`createCollection` `renameCollection` `mapReduce` — and aggregation pipelines
containing `$out` or `$merge`, which write despite looking like reads.

Matching is on method calls (`.insertOne(`), not bare words, so a collection
named `updates` or a field named `insertedAt` reads normally.

**If a write is genuinely needed, ask the user first.** Say what the write is,
which collection, and how many documents it would touch. Only after explicit
approval:

```bash
EPOCH_MONGO_ALLOW_WRITE=1 mongo_query.sh 'db.x.updateOne(...)'
```

Never set that variable in `~/.epoch/env` — it is per-invocation by design, and
making it permanent removes the only guard there is.

Check the role anyway, so you know what you are working with:

```bash
mongo_query.sh 'db.runCommand({connectionStatus: 1}).authInfo'
```

```bash
mongo_query.sh 'db.adminCommand({listDatabases: 1}).databases.map(d => d.name)'
```

## Use

```bash
mongo_query.sh 'db.loan_applications.findOne({_id: 12345})'
mongo_query.sh 'db.getSiblingDB("los").events.find({ticket: "OPS-1399"}).limit(20)'
mongo_query.sh -f query.js
```

**Always limit.** Unlike the SQL script there is no automatic cap — a `find()`
with no `limit()` will stream a whole collection into the context window. Add
`.limit(n)` to every query, and prefer `findOne` when one document answers it.

Useful shapes:

```javascript
// what does a document look like
db.loan_applications.findOne()

// which collections exist
db.getCollectionNames()

// count before fetching
db.events.countDocuments({status: "FAILED"})

// projection keeps the output small
db.loan_applications.find({status: "PENDING"}, {_id: 1, status: 1, updatedAt: 1}).limit(10)

// is the field even present
db.loan_applications.findOne({someNewField: {$exists: true}})
```

## When to reach for it

Same as the SQL database. Phase 2, to settle a blocker rather than raise one —
does this status, flag or config document actually exist. Phase 6, to establish
what the data looked like when QA hit the bug.

`countDocuments` before `find` is worth the extra call: it tells you whether the
answer is one document or ten thousand, and changes what you ask next.

## Restraint

Stage only.

Do not put customer data into a spec. Record what the query established — "the
config document exists with retryEnabled: false" — not the document.

`--eval` runs JavaScript, not a query language with a read-only mode. The write
guard is the boundary here, and it is a text match — do not look for ways around
it. If a query is refused and you believe it is a read, say so and show the
query rather than rewriting it to evade the check.
