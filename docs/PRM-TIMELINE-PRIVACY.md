# PRM last-touch privacy contract

Cloud last-touch rows contain dates, channel and cadence metadata only. Private
message text, iMessage bodies, subjects, excerpts, summaries, HTML, attachments,
embeddings and raw JSON payloads stay on Engine. This applies to both lanes.

Use touch, timeline or interaction in every timeline relation name so hosted
catalog checks cover tables, partitions and views. The permitted shape is:

| Column | Type |
| --- | --- |
| id | UUID or bigint |
| contact_id | bigint |
| occurred_at | timestamp with time zone |
| channel | enum containing only email, imessage, sms, call, meeting or manual |
| cadence_days | integer |
| optional created_at, updated_at | timestamp with time zone |

No other columns are allowed in these relations. Renaming a body to content or
using unbounded text for channel does not pass the contract.

supabase/prm-tests/timeline_privacy.test.sql checks the installed catalog and uses
rolled-back valid/invalid fixtures to verify the guard. The existing staging
script includes every PRM SQL test in hosted database CI. These tests do not
create a production timeline feed or authorize ingestion.

Pat's manually typed CRM notes are separate from last-touch history. An importer
must not copy private source text into contact backgrounds or notes. Librarian
owns the approved curated contact starter slice; full bulk import remains held.
The current application must show an honest empty last-touch history until a
reviewed metadata feed exists.

## Wave 1 aggregates

The [Phase 3 contract](PRM-PHASE3-CONTRACT.md) separately defines
`contact_activity_metadata` for professional contacts. It stores a single
aggregate per contact, channel and observation basis. The Wave 1 catalog test
pins the nine columns and the migration constrains both text categories and
the payload digest. Header and roster observations cannot set cadence.
Family and friend rows may have opaque contact keys but no activity.
The aggregate does not populate a user-facing timeline.
