# Stage database

A read-only connection to stage, for questions the code cannot answer. Two of
the first specs written were blocked on exactly this: whether a status value
exists as a database row, and whether a migration had already run.

## Setup

Credentials live in `~/.epoch/env`, never in `config.json` — the agent reads
config on every run.

```bash
cat >> ~/.epoch/env <<'ENV'
export EPOCH_DB_HOST=stage-db-host
export EPOCH_DB_PORT=3306
export EPOCH_DB_USER=readonly_user
export EPOCH_DB_PASS=...
ENV
chmod 600 ~/.epoch/env
```

`EPOCH_DB_NAME` is deliberately unset. The account reaches several databases,
so there is no sensible default and queries qualify their tables instead.

Confirm what the account can see and do:

```bash
stage_query.sh "SHOW GRANTS FOR CURRENT_USER()"
stage_query.sh "SHOW DATABASES"
```

Expect SELECT only in the grants. Anything wider is worth raising before
relying on it.

## Finding the right database

With no default schema, every query names its database:

```sql
SHOW DATABASES;
SHOW TABLES FROM los_db;
SELECT * FROM los_db.loan_application WHERE id = 12345;
```

To find which database owns a table when you do not know:

```sql
SELECT table_schema, table_name
FROM information_schema.tables
WHERE table_name = 'loan_application';
```

Do not guess the database from the service name — repos and schemas do not
always line up. Look it up once, then record it in the spec's decisions so the
next phase does not repeat the search.

Requires the `mysql` client:

```bash
brew install mysql-client
echo 'export PATH="/opt/homebrew/opt/mysql-client/bin:$PATH"' >> ~/.zshrc
source ~/.zshrc
```

Query timeouts use `gtimeout`, which comes from `brew install coreutils`.
Without it the script still runs — it just relies on the server's own limits
rather than cutting a long query off locally.

## The tunnel

Stage RDS is not directly reachable. Connections go through an SSH tunnel using
a key on your machine, so put the details in `~/.ssh/config` once rather than
retyping a long command:

```
Host stage-db
  HostName        <bastion-host>
  User            <bastion-user>
  IdentityFile    ~/.ssh/<your-key>.pem
  LocalForward    3307 flexi-db-haptik-aurora-cluster.cluster-c9mitehqqxwc.ap-south-1.rds.amazonaws.com:3306
  ServerAliveInterval 30
  ServerAliveCountMax 3
  ExitOnForwardFailure yes
```

Then the tunnel is one command:

```bash
ssh -f -N stage-db        # background
pkill -f 'ssh -f -N stage-db'   # stop
```

And the matching env:

```bash
export EPOCH_DB_HOST=127.0.0.1
export EPOCH_DB_PORT=3307
export EPOCH_TUNNEL_SSH="-f -N stage-db"
```

`127.0.0.1` rather than `localhost` matters — mysql treats `localhost` as a
request for a unix socket and ignores the port, which fails with a confusing
socket error.

With `EPOCH_TUNNEL_SSH` set, `stage_query.sh` opens the tunnel itself when the
local port is not listening. Without it, the script says the tunnel is down and
stops rather than letting mysql produce a vague connection error.

Check what is listening:

```bash
lsof -nP -iTCP -sTCP:LISTEN | grep ssh
```

## Use

```bash
stage_query.sh "SELECT ..."
stage_query.sh -f query.sql
```

Results are capped at 200 rows unless the query sets its own LIMIT, and queries
time out after 20 seconds. Both are adjustable via `EPOCH_DB_MAX_ROWS` and
`EPOCH_DB_TIMEOUT`.

## When to reach for it

**Phase 2, to resolve a blocker rather than raise one.** If a ticket names a
status, config key, or lookup value that does not appear anywhere in the code,
check whether it exists as data before writing "unconfirmed" in the spec:

```sql
SELECT id, name FROM los_db.application_status WHERE name LIKE '%Co-Lender%';
SHOW COLUMNS FROM los_db.loan_application;
SELECT * FROM los_db.config WHERE `key` LIKE '%disburs%';
```

A blocker that a query settles should be settled, not escalated. Record the
answer in `decisions.md` as CONFIRMED with the query as its source.

**Phase 6, to establish what actually happened.** For a QA bug, the row state
tells you whether the code took the path the spec described:

```sql
SELECT id, status, updated_at FROM los_db.loan_application WHERE id = 12345;
SELECT * FROM los_db.audit_log WHERE entity_id = 12345 ORDER BY created_at DESC;
```

**Checking whether a migration ran.** Useful when a ticket assumes schema that
may not be deployed:

```sql
SELECT * FROM los_db.SequelizeMeta ORDER BY name DESC LIMIT 20;
SHOW COLUMNS FROM los_db.<table> LIKE '<column>';
```

## Restraint

Stage only. There is no production configuration here and none should be added
— a question that genuinely needs production data needs a human.

Query for a specific answer, not to explore. Two or three targeted queries
settle a blocker; browsing tables fills the context window with rows nobody
reads.

Do not put customer data into a spec. If a query returns personal or financial
detail, record what it established — "the status row exists, id 47" — not the
rows themselves.

---

# PostgreSQL

Same shape as MySQL above, different script and different connection rules.

```bash
cat >> ~/.epoch/env <<'ENV'
export EPOCH_PG_HOST=127.0.0.1
export EPOCH_PG_PORT=5433
export EPOCH_PG_USER=readonly_user
export EPOCH_PG_PASS=...
export EPOCH_PG_DB=your_database
export EPOCH_PG_TUNNEL_SSH="-f -N stage-pg"
ENV
chmod 600 ~/.epoch/env
```

Or a single URI, which is what most Postgres tooling hands you:

```bash
export EPOCH_PG_URI='postgresql://user:pass@127.0.0.1:5433/dbname'
```

Needs `psql`: `brew install libpq`, then add its bin directory to PATH — it is
keg-only, so brew will not do that for you.

## Confirm the role

```bash
pg_query.sh "SELECT current_user, session_user"
pg_query.sh "SELECT rolname, rolsuper, rolcreatedb, rolcanlogin FROM pg_roles WHERE rolname = current_user"
```

`rolsuper` true means the account can do anything. Raise it rather than relying
on care.

Table-level grants:

```sql
SELECT table_schema, table_name, privilege_type
FROM information_schema.table_privileges
WHERE grantee = current_user
ORDER BY table_schema, table_name;
```

## Two differences that matter

**A database is required, and you cannot cross between them.** Postgres has no
equivalent of MySQL's `db.table` qualification across databases in one session.
To query another database, reconnect with a different `EPOCH_PG_DB`. Within a
database, schemas work the way you would expect: `schema.table`.

**Schemas, not databases, are the usual organising unit.** What would be
separate databases in MySQL are often schemas here.

```sql
SELECT datname FROM pg_database WHERE datistemplate = false;
SELECT schema_name FROM information_schema.schemata;
SELECT table_schema, table_name FROM information_schema.tables
WHERE table_schema NOT IN ('pg_catalog','information_schema')
ORDER BY 1,2;
```

## Shapes worth knowing

```sql
-- columns of a table
SELECT column_name, data_type, is_nullable, column_default
FROM information_schema.columns
WHERE table_schema = 'public' AND table_name = 'loan_application'
ORDER BY ordinal_position;

-- find a table when you know the name but not the schema
SELECT table_schema, table_name FROM information_schema.tables
WHERE table_name = 'loan_application';

-- indexes
SELECT indexname, indexdef FROM pg_indexes
WHERE schemaname = 'public' AND tablename = 'loan_application';

-- row estimate without scanning
SELECT reltuples::bigint FROM pg_class WHERE relname = 'loan_application';
```

Results are capped at 200 rows unless the query sets its own `LIMIT`, and a
server-side `statement_timeout` applies whether or not `gtimeout` is installed.

## Which database a ticket needs

Do not guess from the service name. MySQL and Postgres both exist here, and a
service may use either or both. Check the repo's config or connection string
before assuming which script to reach for — querying the wrong engine produces a
confident "table does not exist" that means nothing.

---

# Backing up `~/.epoch/env`

Every credential Epoch uses lives in one file, and that file has been lost
once. `scripts/env_backup.sh` snapshots it into `~/.epoch/env-backups/`,
keeping the last 12 distinct versions. Both the sweep and the label check call
it before they do anything else, so there is a copy from the last time either
ran.

```
env_backup.sh                 snapshot if it changed
env_backup.sh --list          what is kept
env_backup.sh --restore       restore the newest valid copy
env_backup.sh --restore <f>   restore a specific one
env_backup.sh --keychain      also store it in the login keychain
env_backup.sh --from-keychain restore from the keychain
```

A file that does not parse is saved as `BROKEN.<stamp>` and never becomes the
newest good copy — otherwise the first scheduled run after the damage would
back up the damage and prune the last intact version. `BROKEN.*` files are
never pruned. Restore refuses a backup that does not parse, and keeps what it
replaced as `env.before-restore`.

The directory is `700` and the files `600`, the same exposure as the original:
this protects against deletion and overwriting, not against someone who
already has the account. `--keychain` adds a copy encrypted at rest, which is
the one to use if the laptop is shared or backed up somewhere you do not
control.

The keychain copy is stored base64-encoded. `security ... -w` returns any
value containing newlines as a hex string, so a raw round trip hands back hex
and writes it over the file it was meant to protect. `--from-keychain` decodes
base64 or hex, and refuses to write anything that fails `bash -n` or contains
no `export` lines - `bash -n` alone is not enough, because arbitrary prose is
valid shell.
