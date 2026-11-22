# Example evidence source: PostHog

Use this when the effect of the feature is analytics events (or no events, for example after a consent denial).

## Events per 5-second bucket

Trends has a 1-minute minimum: too coarse for a demo. Use a SQL insight and show it as a bar chart. The `numbers(N)` buckets keep the empty buckets, so a gap shows as zero bars.

```sql
select formatDateTime(toTimeZone(b.bucket, '<tz>'), '%H:%i:%S') as time, count(e.uuid) as events
from (
  select toStartOfInterval(toDateTime('<from>'), toIntervalSecond(5)) + toIntervalSecond(number * 5) as bucket
  from numbers(<N>)
) b
left join (
  select uuid, toStartOfInterval(timestamp, toIntervalSecond(5)) as bucket
  from events
  where timestamp >= '<from>' and timestamp < '<to>' and distinct_id = '<id>'
) e on e.bucket = b.bucket
group by b.bucket order by b.bucket
```

`<N>` = (to − from) / 5 s.

## Query API

`POST /api/environments/<id>/query/` returns a cached result for the same query text. Always send `"refresh": "force_blocking"` in the body.

## SQL editor

The `#q=` URL hash and the Monaco API do not load a query. Type the query as one line. Monaco types over its auto-closed brackets, so the typed text stays correct.
