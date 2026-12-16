"""Isolated PostgreSQL proof. No inherited connection settings or network listener."""
import hashlib
import importlib.util
import time
from copy import deepcopy
from uuid import uuid4
import json
import os
import subprocess
import tempfile
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1] / "supabase"
SPEC = importlib.util.spec_from_file_location("wave1", ROOT.parent / "scripts/test-wave1-postgres.py")
wave1 = importlib.util.module_from_spec(SPEC)
SPEC.loader.exec_module(wave1)


def run(directory, active, legacy=None):
    env = {"PATH": os.environ["PATH"], "LC_ALL": "C", "HOME": str(directory)}
    ctl = ["pg_ctl", "-D", str(directory / "db"), "-w", "-t", "10"]
    client = ["psql", "-XqAtw", "-h", str(directory), "-p", "56205", "-U", "postgres",
              "-d", "postgres", "-v", "ON_ERROR_STOP=1"]

    def sql(source, error=None):
        result = subprocess.run(client, input=source, text=True, capture_output=True, env=env, timeout=35)
        if error is not None:
            if not result.returncode or error not in result.stderr:
                raise AssertionError((error, result.stderr))
        elif result.returncode:
            raise AssertionError(result.stderr)
        return result.stdout.strip()

    def activate():
        sql("BEGIN READ WRITE; ALTER DATABASE postgres SET default_transaction_read_only=on;\n"
            + "".join((ROOT / "prm-activation" / name).read_text()
                      for name in ["01-role.sql", "02-grants.sql", "03-policies.sql"]) + "COMMIT;")

    subprocess.run(["initdb", "-D", str(directory / "db"), "-U", "postgres", "-A", "trust",
                    "--no-locale", "-E", "UTF8"], check=True, env=env, timeout=15, stdout=subprocess.DEVNULL)
    subprocess.run(ctl + ["-l", str(directory / "log"), "-o", f"-k {directory} -p 56205 -c listen_addresses=''",
                          "start"], check=True, env=env, stdout=subprocess.DEVNULL)
    try:
        sql(wave1.BOOT)
        for path in sorted((ROOT / "prm-migrations").glob("*.sql")):
            if legacy == 'computed' and path.name.startswith("20261216000001"):
                check_legacy(sql, path)
                return
            if legacy == 'decisions' and path.name.startswith('20261216000002'):
                check_legacy_decision(sql, path)
                return
            sql(path.read_text())
            if active and path == wave1.WAVE:
                activate()
        if not active:
            activate()
        print("Migrated", "existing" if active else "fresh")
        verify(sql, client, env, active)
    finally:
        subprocess.run(ctl + ["-m", "fast", "stop"], check=True, env=env, stdout=subprocess.DEVNULL)


OWNER = "BEGIN READ WRITE; SET LOCAL statement_timeout='30s'; SET LOCAL lock_timeout='5s';"
PAT = OWNER + " SET LOCAL ROLE prm_pat; SET LOCAL request.jwt.claim.sub='11111111-1111-4111-8111-111111111111';"
ENGINE = OWNER + " SET LOCAL ROLE authenticated; SET LOCAL request.jwt.claim.sub='22222222-2222-4222-8222-222222222222';"
UNKNOWN = ENGINE.replace('22222222-2222-4222-8222-222222222222', '33333333-3333-4333-8333-333333333333')
READ = "SELECT prm.read_intelligence_snapshot_v1();"


def encode(value):
    return json.dumps(value, ensure_ascii=False, sort_keys=True, separators=(',', ':'))


def publish(body):
    prev = "'" + body['expected_generation_id'] + "'" if body['expected_generation_id'] else "NULL"
    args = [prev, "'" + body['idempotency_key'] + "'", "'" + body['authorization_id'] + "'"]
    args.extend("'" + encode(body[k]).replace("'", "''") + "'" for k in ('manifest', 'paths', 'resonance'))
    return 'SELECT prm.replace_intelligence_snapshot_v1(' + ','.join(args) + ');'


def verify(sql, client, env, active):
    def race(first, second, error, while_waiting=None):
        # Both psql sessions are synchronous and joined before returning.
        with subprocess.Popen(client, env=env, text=True, stdin=subprocess.PIPE,
                              stdout=subprocess.PIPE) as holder:
            holder.stdin.write(first + "\nSELECT 'pid='||pg_backend_pid();\n")
            holder.stdin.flush()
            line = holder.stdout.readline()
            while line and not line.startswith('pid='):
                line = holder.stdout.readline()
            pid = int(line.split('=')[1])
            with subprocess.Popen(client, env=env, text=True, stdin=subprocess.PIPE,
                                  stdout=subprocess.PIPE, stderr=subprocess.PIPE) as waiter:
                waiter.stdin.write(second + "\nCOMMIT;\n")
                waiter.stdin.close()
                try:
                    until = time.monotonic() + 3
                    while sql(f"SELECT EXISTS(SELECT FROM pg_stat_activity WHERE {pid}=ANY(pg_blocking_pids(pid)));") != "t":
                        if time.monotonic() > until or waiter.poll() is not None:
                            raise AssertionError("expected lock wait")
                        time.sleep(0.02)
                    if while_waiting:
                        while_waiting()
                finally:
                    holder.stdin.write("COMMIT;\n")
                    holder.stdin.close()
                if holder.wait(timeout=5) or not waiter.wait(timeout=6) or error not in waiter.stderr.read():
                    raise AssertionError(f"expected losing transaction: {error}")

    for name in ('snapshot', 'approval_decisions'):
        source = (ROOT / 'prm-tests' / f'{name}.test.sql').read_text()
        sql(OWNER + source[source.index('DO $proof$'):source.index('SELECT pass(')] + "COMMIT;")
    assert sql("""SELECT NOT has_function_privilege('prm_pat',
        'prm.replace_intelligence_snapshot_v1(uuid,uuid,uuid,jsonb,jsonb,jsonb)','EXECUTE')
        AND NOT has_any_column_privilege('prm_pat','prm.snapshot_input','INSERT')
        AND NOT has_table_privilege('prm_pat','prm.publication_authorizations','SELECT')
        AND has_column_privilege('prm_pat','prm.approval_input','atom_id','INSERT')
        AND has_column_privilege('prm_pat','prm.approval_input','receipt','SELECT')""") == 't'
    vectors = {}
    for name, digest in (
        ('atom', 'a3da0664bd72a850174399cc6b9b7c19225042b9dc52855c8eb4ca2b916ee332'),
        ('request', '5ecdd171c6a4edc2bbb1b8e7b39604b6da14a65316a6ce57638325252ee5c776'),
    ):
        vector = (ROOT / "prm-fixtures" / "phase3" / f"{name}.jcs").read_text().strip()
        assert hashlib.sha256(vector.encode()).hexdigest() == sql(f"SELECT prm.phase3_hash('{vector}');") == digest
        vectors[name] = json.loads(vector)

    source = (ROOT / 'prm-tests/authorization.test.sql').read_text()
    sql(OWNER + source[source.index('INSERT INTO auth.users'):source.index("SET LOCAL statement_timeout='30s';")] +
        """SET LOCAL request.jwt.claim.sub='11111111-1111-4111-8111-111111111111';
        INSERT INTO prm.contacts(id,first_name,classification) OVERRIDING SYSTEM VALUE
          VALUES (4,'Connector','professional'),(5,'Other','professional'),(6,'Race','professional'),
                 (9007199254740993,'Target','professional'); COMMIT;""")
    sql(ENGINE + """INSERT INTO prm.pitch_atoms(id,slug,category,title,claim_summary,proof_points,source_deck_sha256)
      VALUES ('44444444-1111-4111-8111-111111111111','traction-v1','Commercial_Traction','Café 🚀',
        'Synthetic pilot',ARRAY['First','Second'],repeat('d',64)),
        ('44444444-1111-4111-8111-111111111112','moat-v1','Regulatory_Moat','Synthetic','Proof','{}',repeat('e',64));
        COMMIT;""")
    assert sql(ENGINE + "SELECT content_sha256 FROM prm.pitch_atoms WHERE slug='traction-v1'") == vectors['request']['resonance'][0]['content_sha256']
    sql(ENGINE + "UPDATE prm.pitch_atoms SET title='edit';", "permission denied")
    sql(ENGINE + """INSERT INTO prm.pitch_atoms(id,slug,category,title,claim_summary,source_deck_sha256)
        VALUES (gen_random_uuid(),'private-v1','Commercial_Traction','Test','Body: private',repeat('a',64))""",
        'Invalid atom draft')

    def approval(action, key, slug='traction-v1'):
        return f"""SELECT (prm.record_pitch_atom_approval_v1(id,content_sha256,
          source_deck_sha256,'{action}','{key}')).id FROM prm.pitch_atoms WHERE slug='{slug}';"""

    key = uuid4()
    sql(ENGINE + approval('approve', key), 'Invalid approval')
    sql(PAT + approval('approve', key).replace('source_deck_sha256', "repeat('0',64)"), 'Unknown atom')
    first_event = sql(PAT + approval('approve', key) + 'COMMIT;')
    alias = uuid4()
    assert sql(PAT + approval('approve', alias) + 'COMMIT;') == first_event
    assert not sql(UNKNOWN + approval('approve', alias))  # RLS hides the draft
    sql(UNKNOWN + f"SELECT prm.record_pitch_atom_approval_v1(NULL,NULL,NULL,'approve','{alias}');",
        'Invalid approval')
    sql(PAT + approval('revoke', alias), 'Conflicting approval')
    second_event = sql(PAT + approval('approve', uuid4(), 'moat-v1') + 'COMMIT;')
    assert sql('SELECT count(*) FROM prm.pitch_atom_approval_events') == '2'

    def install(auth, cohort='2', capacity=99999999, members='1,2,4,5,9007199254740993',
                targets='9007199254740993', identity='1', approvals='3',
                events=(first_event, second_event), horizon=20):
        event_ids = ','.join(f"'{event}'" for event in events)
        return f"""INSERT INTO prm.publication_authorizations(id,stream_key,actor_id,publisher_commit_sha,
          schema_commit_sha,identity_manifest_sha256,cohort_manifest_sha256,approval_manifest_sha256,
          review_receipt_sha256,evidence_permalink,ego_contact_id,target_ids,member_ids,approval_ids,
          max_database_bytes,max_revision)
        VALUES ('{auth}','phase3-v1','22222222-2222-4222-8222-222222222222',
          repeat('a',40),repeat('b',40),repeat('{identity}',64),repeat('{cohort}',64),repeat('{approvals}',64),repeat('4',64),
          'https://github.com/madden-hq/sovereign-prm/blob/'||repeat('a',40)||'/proof.md',
          1,ARRAY[{targets}]::bigint[],ARRAY[{members}]::bigint[],
          ARRAY[{event_ids}]::uuid[],{capacity},{horizon});"""

    g1 = deepcopy(vectors['request'])
    g1['resonance'][0]['approval_event_id'] = first_event
    auth = g1['authorization_id']
    sql(ENGINE + install(auth), 'permission denied')
    sql(PAT + install(auth), 'permission denied')
    sql(OWNER + install(auth, members='1,3,9007199254740993'), 'nonprofessional')
    race(PAT + "UPDATE prm.contacts SET classification='family' WHERE id=6;",
         OWNER + install(auth, members='1,6,9007199254740993'), 'nonprofessional')
    sql(OWNER + install(auth, events=(uuid4(),)), 'Invalid or conflicting installation')
    sql(OWNER + install(auth) + 'COMMIT;')
    sql(OWNER + install(uuid4(), targets='5'), 'Invalid or conflicting installation')
    sql(OWNER + install(uuid4(), members='1,2,9007199254740993'), 'Invalid or conflicting installation')
    sql(OWNER + "UPDATE prm.publication_authorizations SET max_revision=100;", 'Immutable authorization')
    sql(ENGINE + "INSERT INTO prm.snapshot_input(receipt) VALUES ('{}');", 'permission denied')
    sql(ENGINE + publish(vectors['request']), 'Unmapped identity or approval')
    sql(UNKNOWN + publish(g1), 'Invalid publication')
    sql(ENGINE + 'UPDATE prm.snapshot_head SET revision=7;', 'permission denied')
    sql(ENGINE + 'INSERT INTO prm.snapshot_generations DEFAULT VALUES;', 'permission denied')
    sql(ENGINE + 'INSERT INTO prm.snapshot_targets DEFAULT VALUES;', 'permission denied')
    sql(ENGINE + 'INSERT INTO prm.computed_warm_paths DEFAULT VALUES;', 'permission denied')
    sql(ENGINE + 'UPDATE prm.computed_pitch_resonance SET resonance_rank=1;', 'permission denied')
    sql(PAT + "UPDATE prm.contacts SET classification='friend' WHERE id=5;", 'blocked')
    assert not sql(PAT + READ)

    def path(rank, edge):
        return dict(target_contact_id='9007199254740993', path_rank=rank,
                    ordered_contact_ids=['1', '4', '9007199254740993'],
                    ordered_edge_types=['colleague', edge], path_score='0.7')

    g1['paths'] = [path(1, 'board'), path(2, 'alumni')]
    second = dict(g1['resonance'][0], pitch_atom_id='44444444-1111-4111-8111-111111111112',
                  resonance_rank=2, category='Regulatory_Moat', approval_event_id=second_event,
                  content_sha256=sql(ENGINE + "SELECT content_sha256 FROM prm.pitch_atoms WHERE slug='moat-v1'"))
    g1['resonance'].append(second)
    g1['manifest']['targets'][0].update(path_count=2, resonance_count=2)
    for field in ('publisher_commit_sha', 'schema_commit_sha', 'identity_manifest_sha256',
                  'approval_manifest_sha256', 'cohort_manifest_sha256'):
        bad = deepcopy(g1)
        bad['manifest'][field] = '0' * len(bad['manifest'][field])
        sql(ENGINE + publish(bad), 'Authorization')
    for field, value, reason in (
        ('ego_contact_id', '4', 'Unmapped'), ('targets', [], 'Unmapped'), ('unknown', 'test', 'Noncanonical')
    ):
        bad = deepcopy(g1)
        bad['manifest'][field] = value
        sql(ENGINE + publish(bad), reason)
    for field, value, reason in (
        ('ordered_contact_ids', ['1', '3', '9007199254740993'], 'Unmapped'),
        ('ordered_contact_ids', ['1', '1', '9007199254740993'], 'Invalid path'),
        ('ordered_edge_types', ['email', 'board'], 'check constraint'),
        ('target_contact_id', '09007199254740993', 'Noncanonical'),
        ('ordered_contact_ids', ['4', '1', '9007199254740993'], 'Path invalid')
    ):
        bad = deepcopy(g1)
        bad['paths'][0][field] = value
        sql(ENGINE + publish(bad), reason)
    for uri in ('https://example.invalid/proof', 'https://example.invalid/proof?q=private'):
        bad = deepcopy(g1)
        bad['resonance'][0].update(source_badge='public_source', source_uri=uri, public_excerpt='Unreviewed')
        sql(ENGINE + publish(bad), 'Resonance evidence')
    bad = deepcopy(g1)
    bad['resonance'][0].update(source_badge='private_pointer', evidence_blob_id='blob:test', public_excerpt='Hidden')
    sql(ENGINE + publish(bad), 'check constraint')
    size = "SELECT pg_database_size(current_database())"
    # Direct operation-view DML invokes the same checks, with no writable receipt.
    raw = publish(g1).replace('SELECT prm.replace_intelligence_snapshot_v1(',
        'INSERT INTO prm.snapshot_input(expected_generation_id,idempotency_key,authorization_id,manifest,paths,resonance) VALUES (')
    sql(PAT.replace('prm_pat', 'authenticated') + raw, 'Invalid publication')
    sql(ENGINE + raw.replace('colleague', 'ego'), 'check constraint')
    assert sql("SELECT count(*) FROM prm.snapshot_generations") == '0'
    before = int(sql(size))
    receipt = sql(ENGINE + publish(g1) + 'COMMIT;')
    assert json.loads(receipt)['payload_sha256'] == hashlib.sha256(encode(g1).encode()).hexdigest()
    first = json.loads(sql(PAT + READ))
    prev = first['generation_id']
    assert len(first['paths']) == len(first['resonance']) == 2
    assert not sql(UNKNOWN + READ)
    assert json.loads(sql(PAT.replace('prm_pat','authenticated') + READ)) == first
    sql(ENGINE + raw + 'COMMIT;')
    assert sql(ENGINE + "SELECT count(*) FROM prm.snapshot_generations") == '1'
    assert sql(UNKNOWN + "SELECT count(*) FROM prm.snapshot_generations") == '0'
    sql(OWNER + f"INSERT INTO prm.snapshot_targets VALUES ('{prev}',5,0,0);", 'sealed')
    print('G6/G7 I1 A1/A3 catalog, grants, raw writes, authorization, vectors and evidence passed')

    def advance(body, generation, day):
        out = deepcopy(body)
        out['expected_generation_id'] = generation
        out['idempotency_key'] = str(uuid4())
        out['manifest']['source_at'] = f'2026-01-{day:02d}T03:04:05.123456Z'
        return out

    g2 = advance(g1, prev, 3)
    g2['paths'] = [path(1, 'alumni'), path(2, 'board')]
    g2['resonance'] = [dict(second, resonance_rank=1), dict(g1['resonance'][0], resonance_rank=2)]
    bad = deepcopy(g2)
    bad['manifest']['targets'][0]['resonance_count'] = 3
    sql(ENGINE + publish(bad), 'incomplete')
    bad = deepcopy(g2)
    bad['resonance'][0]['content_sha256'] = '0' * 64
    sql(ENGINE + publish(bad), 'foreign key')
    bad = deepcopy(g2)
    bad['resonance'][0]['category'] = 'Deal_Structure'
    sql(ENGINE + publish(bad), 'category must match')
    bad = deepcopy(g2)
    bad['resonance'][0]['unexpected'] = 'unrecognized'
    sql(ENGINE + publish(bad), 'Noncanonical request')
    assert sql("SELECT count(*) FROM prm.snapshot_generations") == '1'

    def read_first():
        assert json.loads(sql(PAT + READ)) == first

    race(ENGINE + publish(g2), ENGINE + publish(advance(g1, prev, 4)), 'predecessor', read_first)
    current = json.loads(sql(PAT + READ))
    head = current['generation_id']
    assert head != prev and all(row['generation_id'] == head for row in current['paths'] + current['resonance'])
    assert current['paths'][0]['ordered_edge_types'][-1] == 'alumni'
    assert current['resonance'][0]['approval_event_id'] == second_event
    assert sql(ENGINE + publish(g1)) == receipt
    assert json.loads(sql(PAT + READ)) == current
    assert sql(PAT + 'SELECT count(*) FROM prm.computed_warm_paths') == '2'
    assert sql(ENGINE + 'SELECT count(*) FROM prm.snapshot_generations') == '2'
    assert sql("SELECT count(*) FROM prm.computed_warm_paths") == '4'
    sql(ENGINE + publish(dict(g1, paths=[])), 'Conflicting publication')
    sql(ENGINE + publish(advance(g2, head, 3)), 'freshness')
    print('G1/G3/G4/G5 paired rank swap, CAS wait, rollback and replay passed', before, int(sql(size)))

    sql(OWNER + "UPDATE prm.snapshot_generations SET activated_at=now();", 'Immutable generation')
    sql(OWNER + f"SET LOCAL request.jwt.claim.sub='22222222-2222-4222-8222-222222222222';"
        f"UPDATE prm.snapshot_head SET generation_id='{prev}',revision=1;", 'predecessor')
    assert json.loads(sql(PAT + READ)) == current
    sql(ENGINE + "UPDATE prm.snapshot_generations SET revision=10;", 'permission denied')
    sql(PAT + "INSERT INTO prm.dedupe_decisions DEFAULT VALUES;", 'permission denied')
    sql(ENGINE + "INSERT INTO prm.pitch_atom_approval_events DEFAULT VALUES;", 'permission denied')
    sql(ENGINE + "UPDATE prm.pitch_atom_approval_events SET action='revoke';", 'permission denied')
    sql(ENGINE + "DELETE FROM prm.computed_warm_paths;", 'permission denied')
    sql(PAT + "UPDATE prm.dismissed_paths SET reason='edited';", 'permission denied')
    sql(ENGINE + "SET LOCAL statement_timeout=0;" + publish(g2), 'Invalid publication')
    sql(PAT + "SELECT prm.dismiss_path(NULL,NULL);", 'Use dismiss_path_v2')
    for field in ('title', 'claim_summary', 'proof_points'):
        fields = dict(title="'Test'", claim_summary="'Test'", proof_points="'{}'")
        fields[field] = "ARRAY['Subject : hidden']" if field == 'proof_points' else "'Confidential draft'"
        sql(ENGINE + f"""INSERT INTO prm.pitch_atoms(id,slug,category,title,claim_summary,proof_points,source_deck_sha256)
            VALUES(gen_random_uuid(),'bad-v1','Commercial_Traction',{fields['title']},{fields['claim_summary']},
            {fields['proof_points']},repeat('d',64))""", 'Invalid atom draft')

    def dismiss(row):
        return f"SELECT (prm.dismiss_path_v2('{row['id']}','{row['generation_id']}','skip')).id;"

    stale, chosen = current['paths']
    dismissal = dismiss(chosen)
    sql(ENGINE + dismissal, 'Invalid dismissal')
    dismissal_id = sql(PAT + dismissal + "COMMIT;")
    sql(PAT + dismissal.replace("'skip'", "'other'"), 'Conflicting dismissal')
    assert json.loads(sql(PAT + READ))['paths'] == [stale]
    for role in (ENGINE, PAT):
        for view in ('computed_warm_paths', 'computed_warm_paths_summary'):
            assert sql(role + f"SELECT id FROM prm.{view}") == stale['id']
    assert sql(ENGINE + "SELECT path_signature FROM prm.dismissed_paths") == chosen['path_signature']
    g3 = advance(g2, head, 4)
    sql(ENGINE + publish(g3), 'dismissed')
    g3['paths'].pop()
    g3['manifest']['targets'][0]['path_count'] = 1
    race(ENGINE + publish(g3), PAT + dismiss(stale), 'Stale dismissal')
    assert sql(PAT + dismissal) == dismissal_id
    assert json.loads(sql(ENGINE + publish(g2)))['generation_id'] == head
    active3 = json.loads(sql(PAT + READ))
    assert len(active3['paths']) == 1 and active3['paths'][0]['path_signature'] == stale['path_signature']
    print('D3 dismissal, alternatives, retirement race and replay passed')

    head = active3['generation_id']
    g4 = advance(g3, head, 5)
    revoke = approval('revoke', uuid4())
    race(PAT + revoke, ENGINE + publish(g4), 'Resonance evidence')
    revoke_id = sql(PAT + revoke)
    assert revoke_id != first_event
    assert sql(PAT + approval('approve', alias)) == first_event
    assert sql(PAT + revoke) == revoke_id
    sql(PAT + revoke.replace("'revoke'", "'approve'"), 'Conflicting approval')
    assert sql("SELECT count(*) FROM prm.pitch_atom_approval_events") == '3'
    sql(OWNER + install(uuid4()), 'Invalid or conflicting installation')
    again = sql(PAT + approval('approve', uuid4()) + 'COMMIT;')
    assert again != first_event
    sql(ENGINE + publish(g4), 'Resonance evidence')
    for role in (PAT, ENGINE):
        visible = json.loads(sql(role + READ))
        assert visible['generation_id'] == head and visible['paths'] == active3['paths']
        assert visible['resonance'] == [active3['resonance'][0]]
        assert sql(role + "SELECT approval_event_id FROM prm.computed_pitch_resonance_summary") == second_event
    assert sql(ENGINE + publish(g1)) == receipt
    print('A2 revoke wait, current visibility, no resurrection and historical replay passed')

    def register(new_id, **kwargs):
        return install(new_id, approvals='7', events=(again, second_event), **kwargs)

    new_id = str(uuid4())
    sql(OWNER + register(new_id) + "COMMIT;")
    sql(ENGINE + publish(g4), 'Authorization')
    g4['authorization_id'] = new_id
    g4['manifest']['approval_manifest_sha256'] = '7' * 64
    g4['resonance'][1]['approval_event_id'] = again
    sql(ENGINE + publish(g4) + 'COMMIT;')
    current = json.loads(sql(PAT + READ))
    assert current['resonance'][1]['approval_event_id'] == again
    empty = advance(g4, current['generation_id'], 6)
    empty.update(paths=[], resonance=[])
    empty['manifest']['targets'][0].update(path_count=0, resonance_count=0)
    sql(ENGINE + publish(empty) + 'COMMIT;')
    zero = json.loads(sql(PAT + READ))
    assert zero['targets'] == ['9007199254740993'] and zero['paths'] == zero['resonance'] == []
    removed = advance(empty, zero['generation_id'], 7)
    removed['manifest']['targets'] = []
    sql(ENGINE + publish(removed), 'Unmapped')
    removed['authorization_id'] = str(uuid4())
    removed['manifest']['cohort_manifest_sha256'] = '6' * 64
    sql(OWNER + register(removed['authorization_id'], targets='', cohort='6') + 'COMMIT;')
    sql(ENGINE + publish(removed) + 'COMMIT;')
    retired = json.loads(sql(PAT + READ))
    assert retired['targets'] == retired['paths'] == retired['resonance'] == []
    assert sql(PAT + "SELECT count(*) FROM prm.snapshot_generations") == '1'
    assert sql(PAT + "SELECT count(*) FROM prm.snapshot_targets") == '0'
    assert sql("SELECT count(*) FROM prm.snapshot_targets") == '5'
    sql(PAT + "UPDATE prm.contacts SET classification='friend' WHERE id=4;", 'blocked')
    full = advance(removed, retired['generation_id'], 8)
    full['authorization_id'] = str(uuid4())
    sql(OWNER + register(full['authorization_id'], targets='', cohort='6', capacity=int(sql(size)) + 1) + 'COMMIT;')
    sql(ENGINE + publish(full), 'capacity exhausted')
    assert json.loads(sql(PAT + READ)) == retired
    assert sql("SELECT count(*) FROM prm.snapshot_generations") == '6'
    assert sql(ENGINE + publish(g1)) == receipt and sql(PAT + dismissal) == dismissal_id
    print('G2 explicit empty, target retirement, retained classification and capacity stop passed')

    ids = [uuid4() for _ in range(4)]

    def candidate(v):
        return f"""INSERT INTO prm.dedupe_candidates(id,left_contact_id,right_contact_id,candidate_version,
          method,score,computed_at) VALUES ('{ids[v-1]}',1,2,{v},'name_company_review',0.9,now());"""

    def decision(v, survivor, request, action='accept'):
        return f"""SELECT (prm.record_dedupe_decision_v2('{ids[v-1]}',{v},'{action}',NULL,
          '{request}',{survivor})).id;"""

    sql(ENGINE + candidate(1) + 'COMMIT;')
    dkey = uuid4()
    for value, action in [('NULL', 'accept'), (4, 'accept'), (1, 'reject')]:
        sql(PAT + decision(1, value, dkey, action), 'invalid survivor')
    left = decision(1, 1, dkey)
    sql(ENGINE + left, 'Invalid decision')
    sql(PAT + f"SELECT prm.record_dedupe_decision('{ids[0]}',1,'accept',NULL,'{dkey}');", 'invalid survivor')
    first_id = sql(PAT + left + 'COMMIT;')
    sql(PAT + decision(1, 2, dkey), 'Conflicting decision')
    sql(ENGINE + candidate(2) + 'COMMIT;')
    race(ENGINE + candidate(3), PAT + decision(2, 2, uuid4()), 'Stale candidate')
    assert sql(PAT + left) == first_id
    sql(PAT + decision(3, 2, uuid4()) + 'COMMIT;')
    sql(ENGINE + candidate(4) + 'COMMIT;')
    sql(PAT + decision(4, 'NULL', uuid4(), 'reject') + 'COMMIT;')
    assert sql(ENGINE + """SELECT decision, survivor_contact_id FROM prm.dedupe_decisions
      ORDER BY candidate_version""") == "accept|1\naccept|2\nreject|"
    print('D1/D2 directional cloud receipts, candidate race, v1 restriction and replay passed')

    state = """SELECT jsonb_build_array((SELECT jsonb_agg(r) FROM prm.relationships r),
        (SELECT jsonb_agg(s) FROM prm.contact_engine_state s),
        (SELECT jsonb_agg(s) FROM prm.company_engine_state s),
        (SELECT jsonb_agg(s) FROM prm.snapshot_head s))"""
    baseline = sql(state)
    for stage in ('Warm_Intro_Requested', 'First_Meeting', 'Partner_Pitch_Data_Room',
                  'Soft_Circle', 'Term_Sheet_Docs', 'Wired', 'Target'):
        sql(PAT + f"""UPDATE prm.deals SET stage='{stage}',amount=amount+1,name='Synthetic',
            contact_ids=ARRAY[2::bigint] WHERE id=1; COMMIT;""")
        assert sql("SELECT stage FROM prm.deals WHERE id=1") == stage and sql(state) == baseline
    print('D4 cloud deal edits leave relationship, Engine state and snapshot unchanged')
    if not active:
        scale(sql, g4, install, advance, approval)


def scale(sql, template, install, advance, approval):
    """Fill all 189 x (5 + 3) slots. This is synthetic capacity evidence only."""
    sql(OWNER + """SET LOCAL request.jwt.claim.sub='11111111-1111-4111-8111-111111111111';
      INSERT INTO prm.contacts(id,first_name,classification) OVERRIDING SYSTEM VALUE
      SELECT i,'Fixture '||i,'professional' FROM generate_series(10,203) i; COMMIT;""")
    sql(ENGINE + """INSERT INTO prm.pitch_atoms(id,slug,category,title,claim_summary,source_deck_sha256)
      VALUES(gen_random_uuid(),'deal-v1','Deal_Structure','Synthetic','Example',repeat('e',64)); COMMIT;""")
    third = sql(PAT + approval('approve', uuid4(), 'deal-v1') + 'COMMIT;')
    atom = json.loads(sql(ENGINE + """SELECT json_build_object('category',category,'content_sha256',
      content_sha256,'pitch_atom_id',id) FROM prm.pitch_atoms WHERE slug='deal-v1';"""))
    options = template['resonance'] + [dict(template['resonance'][0], **atom, approval_event_id=third)]
    auth = str(uuid4())
    targets = list(map(str, range(15, 204)))
    setup = install(auth, members='1,' + ','.join(map(str, range(10, 204))), targets=','.join(targets),
                    identity='a', cohort='b', approvals='c', horizon=8,
                    events=[option['approval_event_id'] for option in options])
    sql(OWNER + setup + 'COMMIT;')
    body = deepcopy(template)
    body.update(authorization_id=auth, paths=[], resonance=[])
    body['manifest'].update(identity_manifest_sha256='a'*64, cohort_manifest_sha256='b'*64,
                            approval_manifest_sha256='c'*64, targets=[])
    for t in targets:
        body['manifest']['targets'].append(dict(target_contact_id=t, path_count=5, resonance_count=3))
        for rank in range(1, 6):
            body['paths'].append(dict(template['paths'][0], target_contact_id=t, path_rank=rank,
                                      ordered_contact_ids=['1', str(9 + rank), t]))
        for rank, option in enumerate(options, 1):
            body['resonance'].append(dict(option, target_contact_id=t, resonance_rank=rank))

    def sizes():
        return list(map(int, sql("""SELECT pg_database_size(current_database()),
          sum(pg_total_relation_size(oid)) FROM pg_class WHERE relnamespace='prm'::regnamespace
          AND relname IN ('snapshot_generations','snapshot_targets','snapshot_head',
                          'computed_warm_paths','computed_pitch_resonance')""").split('|')))

    head = sql('SELECT generation_id FROM prm.snapshot_head')
    before = sizes()
    for day in (9, 10):
        request = advance(body, head, day)
        receipt = json.loads(sql(ENGINE + publish(request) + 'COMMIT;'))
        assert receipt['payload_sha256'] == hashlib.sha256(encode(request).encode()).hexdigest()
        head = receipt['generation_id']
        result = json.loads(sql(PAT + READ))
        assert result['generation_id'] == head
        assert [len(result[k]) for k in ('targets', 'paths', 'resonance')] == [189, 945, 567]
        after = sizes()
        print('189 targets / 945 paths / 567 resonance. DB bytes', after[0],
              'table and index growth', after[1] - before[1])
        before = after
    sql(ENGINE + publish(advance(body, head, 11)), 'capacity exhausted')
    assert sql('SELECT generation_id FROM prm.snapshot_head') == head
    assert sql('SELECT count(*) FROM prm.snapshot_generations') == '8'
    assert json.loads(sql(ENGINE + publish(request))) == receipt
    print('G2/G4 finite revision horizon preserves the head and receipts')


def check_legacy(sql, migration):
    source = (ROOT / 'prm-tests/authorization.test.sql').read_text()
    seed = source[source.index('INSERT INTO auth.users'):source.index("SET LOCAL statement_timeout='30s';")]
    sql(OWNER + seed + """INSERT INTO prm.computed_warm_paths(target_contact_id,path_rank,
      ordered_contact_ids,ordered_edge_types,hop_count,path_score,primary_connector_id,computed_at)
      VALUES(2,1,ARRAY[1,2],ARRAY['board'],1,0.5,2,now()); COMMIT;""")
    sql(migration.read_text(), 'Legacy rows need')
    assert sql("SELECT count(*),to_regclass('prm.snapshot_head') IS NULL FROM prm.computed_warm_paths") == '1|t'
    print('Legacy computed rows block migration without loss or automatic activation')


def check_legacy_decision(sql, migration):
    source = (ROOT / 'prm-tests/authorization.test.sql').read_text()
    seed = source[source.index('INSERT INTO auth.users'):source.index("SET LOCAL statement_timeout='30s';")]
    candidate, key = uuid4(), uuid4()
    request = f"SELECT (prm.record_dedupe_decision('{candidate}',1,'accept',NULL,'{key}')).id;"
    sql(OWNER + seed + f"""INSERT INTO prm.dedupe_candidates(id,left_contact_id,right_contact_id,candidate_version,
        method,score,computed_at) VALUES ('{candidate}',1,2,1,'name_company_review',0.9,now()); COMMIT;""")
    original = sql(PAT + request + 'COMMIT;')
    sql(migration.read_text())
    assert sql(PAT + request) == original
    assert sql(ENGINE + "SELECT decision,survivor_contact_id IS NULL FROM prm.dedupe_decisions") == 'accept|t'
    sql(PAT + request.replace(str(key), str(uuid4())), 'invalid survivor')
    print('D2 legacy accept remains explicitly unresolved with replay only')


if __name__ == '__main__':

    if not __debug__:
        raise RuntimeError("Assertions required")
    for preactivated, legacy in ((False, None), (True, None), (False, 'computed'), (True, 'decisions')):
        with tempfile.TemporaryDirectory(prefix='prm805-', dir='/tmp') as tmp:
            run(Path(tmp), preactivated, legacy)
