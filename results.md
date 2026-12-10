| class | reads | fault | pre-#292 | main | +no-recreate | +tags | +grace | +tags+grace | +all |
|---|---|---|---|---|---|---|---|---|---|
| name | consistent | none | ok | ok | ok | ok | ok | ok | ok |
| name | consistent | lost | ok | ok | ok | ok | ok | ok | ok |
| name | consistent | sdk-retry | orphan, lost-fin | orphan, lost-fin | orphan, lost-fin | ok | orphan, lost-fin | ok | ok |
| name | consistent | crash | ok | ok | ok | ok | ok | ok | ok |
| name | consistent | patch-fail | ok | ok | ok | ok | ok | ok | ok |
| name | consistent | 2-pods | orphan, lost-fin | orphan, lost-fin | orphan, lost-fin | orphan | orphan, lost-fin | orphan | orphan |
| name | consistent | 2-crs+crash | foreign-write, foreign-delete | foreign-write, foreign-delete | foreign-write, foreign-delete | ok | foreign-write, foreign-delete | ok | ok |
| name | consistent | foreign+crash | foreign-write, foreign-delete | foreign-write, foreign-delete | foreign-write, foreign-delete | ok | foreign-write, foreign-delete | ok | ok |
| name | consistent | rename | dup | dup | ok | dup | dup | dup | ok |
| name | lag-short | none | ok | ok | ok | ok | ok | ok | ok |
| name | lag-short | lost | orphan, lost-fin | orphan, lost-fin | orphan, lost-fin | orphan | ok | ok | ok |
| name | lag-short | sdk-retry | orphan, lost-fin | orphan, lost-fin | orphan, lost-fin | orphan | orphan, lost-fin | ok | ok |
| name | lag-short | crash | orphan, lost-fin | orphan, lost-fin | orphan, lost-fin | orphan | ok | ok | ok |
| name | lag-short | patch-fail | ok | ok | ok | ok | ok | ok | ok |
| name | lag-short | 2-pods | orphan, lost-fin | orphan, lost-fin | orphan, lost-fin | orphan | orphan, lost-fin | orphan | orphan |
| name | lag-short | 2-crs+crash | lost-fin, foreign-write, foreign-delete | lost-fin, foreign-write, foreign-delete | lost-fin, foreign-write, foreign-delete | ok | foreign-write, foreign-delete | ok | ok |
| name | lag-short | foreign+crash | orphan, lost-fin, foreign-write, foreign-delete | orphan, lost-fin, foreign-write, foreign-delete | orphan, lost-fin, foreign-write, foreign-delete | orphan | foreign-write, foreign-delete | ok | ok |
| name | lag-short | rename | dup | dup | ok | dup | dup | dup | ok |
| name | lag-long | none | orphan, lost-fin | orphan, lost-fin | orphan | orphan | ok | ok | ok |
| name | lag-long | lost | orphan, lost-fin | orphan, lost-fin | orphan, lost-fin | orphan | ok | ok | ok |
| name | lag-long | sdk-retry | orphan, lost-fin | orphan, lost-fin | orphan, lost-fin | orphan | orphan, lost-fin | ok | ok |
| name | lag-long | crash | orphan, lost-fin | orphan, lost-fin | orphan, lost-fin | orphan | ok | ok | ok |
| name | lag-long | patch-fail | orphan, lost-fin | orphan, lost-fin | orphan | orphan | ok | ok | ok |
| name | lag-long | 2-pods | orphan, lost-fin | orphan, lost-fin | orphan, lost-fin | orphan | orphan, lost-fin | orphan | orphan |
| name | lag-long | 2-crs+crash | lost-fin, foreign-write, foreign-delete | lost-fin, foreign-write, foreign-delete | lost-fin, foreign-write, foreign-delete | ok | foreign-write, foreign-delete | ok | ok |
| name | lag-long | foreign+crash | orphan, lost-fin, foreign-write, foreign-delete | orphan, lost-fin, foreign-write, foreign-delete | orphan, lost-fin, foreign-write, foreign-delete | orphan | foreign-write, foreign-delete | ok | ok |
| name | lag-long | rename | dup, lost-fin | dup, lost-fin | ok | dup | dup | dup | ok |
| named-id | consistent | none | ok | ok | ok | ok | ok | ok | ok |
| named-id | consistent | lost | orphan, lost-fin | orphan, lost-fin | orphan, lost-fin | ok | orphan, lost-fin | ok | ok |
| named-id | consistent | sdk-retry | orphan, lost-fin | orphan, lost-fin | orphan, lost-fin | ok | orphan, lost-fin | ok | ok |
| named-id | consistent | crash | orphan, lost-fin | orphan, lost-fin | orphan, lost-fin | ok | orphan, lost-fin | ok | ok |
| named-id | consistent | patch-fail | orphan, lost-fin | ok | ok | ok | ok | ok | ok |
| named-id | consistent | 2-pods | orphan, lost-fin | orphan, lost-fin | orphan, lost-fin | orphan | orphan, lost-fin | orphan | orphan |
| named-id | consistent | 2-crs+crash | orphan, lost-fin | orphan, lost-fin | orphan, lost-fin | ok | orphan, lost-fin | ok | ok |
| named-id | consistent | foreign+crash | orphan, lost-fin | orphan, lost-fin | orphan, lost-fin | ok | orphan, lost-fin | ok | ok |
| named-id | consistent | rename | ok | ok | ok | ok | ok | ok | ok |
| named-id | lag-short | none | ok | ok | ok | ok | ok | ok | ok |
| named-id | lag-short | lost | orphan, lost-fin | orphan, lost-fin | orphan, lost-fin | orphan | orphan, lost-fin | ok | ok |
| named-id | lag-short | sdk-retry | orphan, lost-fin | orphan, lost-fin | orphan, lost-fin | orphan | orphan, lost-fin | ok | ok |
| named-id | lag-short | crash | orphan, lost-fin | orphan, lost-fin | orphan, lost-fin | orphan | orphan, lost-fin | ok | ok |
| named-id | lag-short | patch-fail | orphan, lost-fin | ok | ok | ok | ok | ok | ok |
| named-id | lag-short | 2-pods | orphan, lost-fin | orphan, lost-fin | orphan, lost-fin | orphan | orphan, lost-fin | orphan | orphan |
| named-id | lag-short | 2-crs+crash | orphan, lost-fin | orphan, lost-fin | orphan, lost-fin | orphan | orphan, lost-fin | ok | ok |
| named-id | lag-short | foreign+crash | orphan, lost-fin | orphan, lost-fin | orphan, lost-fin | orphan | orphan, lost-fin | ok | ok |
| named-id | lag-short | rename | ok | ok | ok | ok | ok | ok | ok |
| named-id | lag-long | none | orphan, lost-fin | orphan, lost-fin | orphan | orphan | ok | ok | ok |
| named-id | lag-long | lost | orphan, lost-fin | orphan, lost-fin | orphan, lost-fin | orphan | orphan, lost-fin | ok | ok |
| named-id | lag-long | sdk-retry | orphan, lost-fin | orphan, lost-fin | orphan, lost-fin | orphan | orphan, lost-fin | ok | ok |
| named-id | lag-long | crash | orphan, lost-fin | orphan, lost-fin | orphan, lost-fin | orphan | orphan, lost-fin | ok | ok |
| named-id | lag-long | patch-fail | orphan, lost-fin | orphan, lost-fin | orphan | orphan | ok | ok | ok |
| named-id | lag-long | 2-pods | orphan, lost-fin | orphan, lost-fin | orphan, lost-fin | orphan | orphan, lost-fin | orphan | orphan |
| named-id | lag-long | 2-crs+crash | orphan, lost-fin | orphan, lost-fin | orphan, lost-fin | orphan | orphan, lost-fin | ok | ok |
| named-id | lag-long | foreign+crash | orphan, lost-fin | orphan, lost-fin | orphan, lost-fin | orphan | orphan, lost-fin | ok | ok |
| named-id | lag-long | rename | dup, lost-fin | dup, lost-fin | ok | dup | ok | ok | ok |
| gen/none | consistent | none | ok | ok | ok | ok | ok | ok | ok |
| gen/none | consistent | lost | orphan, dup | orphan, dup | orphan, dup | ok | orphan, dup | ok | ok |
| gen/none | consistent | sdk-retry | orphan, dup | orphan, dup | orphan, dup | orphan, dup | orphan, dup | orphan, dup | orphan, dup |
| gen/none | consistent | crash | orphan, dup | orphan, dup | orphan, dup | ok | orphan, dup | ok | ok |
| gen/none | consistent | patch-fail | orphan, dup | ok | ok | ok | ok | ok | ok |
| gen/none | consistent | 2-pods | orphan, dup | orphan, dup | orphan, dup | orphan, dup | orphan, dup | orphan, dup | orphan, dup |
| gen/none | lag-short | none | ok | ok | ok | ok | ok | ok | ok |
| gen/none | lag-short | lost | orphan, dup | orphan, dup | orphan, dup | orphan, dup | orphan, dup | ok | ok |
| gen/none | lag-short | sdk-retry | orphan, dup | orphan, dup | orphan, dup | orphan, dup | orphan, dup | orphan, dup | orphan, dup |
| gen/none | lag-short | crash | orphan, dup | orphan, dup | orphan, dup | orphan, dup | orphan, dup | ok | ok |
| gen/none | lag-short | patch-fail | orphan, dup | ok | ok | ok | ok | ok | ok |
| gen/none | lag-short | 2-pods | orphan, dup | orphan, dup | orphan, dup | orphan, dup | orphan, dup | orphan, dup | orphan, dup |
| gen/none | lag-long | none | orphan, dup | orphan, dup | orphan | orphan, dup | ok | ok | ok |
| gen/none | lag-long | lost | orphan, dup | orphan, dup | orphan, dup | orphan, dup | orphan, dup | ok | ok |
| gen/none | lag-long | sdk-retry | orphan, dup | orphan, dup | orphan, dup | orphan, dup | orphan, dup | orphan, dup | orphan, dup |
| gen/none | lag-long | crash | orphan, dup | orphan, dup | orphan, dup | orphan, dup | orphan, dup | ok | ok |
| gen/none | lag-long | patch-fail | orphan, dup | orphan, dup | orphan | orphan, dup | ok | ok | ok |
| gen/none | lag-long | 2-pods | orphan, dup | orphan, dup | orphan, dup | orphan, dup | orphan, dup | orphan, dup | orphan, dup |
| gen/call | consistent | none | ok | ok | ok | ok | ok | ok | ok |
| gen/call | consistent | lost | orphan, dup | orphan, dup | orphan, dup | ok | orphan, dup | ok | ok |
| gen/call | consistent | crash | orphan, dup | orphan, dup | orphan, dup | ok | orphan, dup | ok | ok |
| gen/call | consistent | patch-fail | orphan, dup | ok | ok | ok | ok | ok | ok |
| gen/call | consistent | 2-pods | orphan, dup | orphan, dup | orphan, dup | orphan, dup | orphan, dup | orphan, dup | orphan, dup |
| gen/call | lag-short | none | ok | ok | ok | ok | ok | ok | ok |
| gen/call | lag-short | lost | orphan, dup | orphan, dup | orphan, dup | orphan, dup | orphan, dup | ok | ok |
| gen/call | lag-short | crash | orphan, dup | orphan, dup | orphan, dup | orphan, dup | orphan, dup | ok | ok |
| gen/call | lag-short | patch-fail | orphan, dup | ok | ok | ok | ok | ok | ok |
| gen/call | lag-short | 2-pods | orphan, dup | orphan, dup | orphan, dup | orphan, dup | orphan, dup | orphan, dup | orphan, dup |
| gen/call | lag-long | none | orphan, dup | orphan, dup | orphan | orphan, dup | ok | ok | ok |
| gen/call | lag-long | lost | orphan, dup | orphan, dup | orphan, dup | orphan, dup | orphan, dup | ok | ok |
| gen/call | lag-long | crash | orphan, dup | orphan, dup | orphan, dup | orphan, dup | orphan, dup | ok | ok |
| gen/call | lag-long | patch-fail | orphan, dup | orphan, dup | orphan | orphan, dup | ok | ok | ok |
| gen/call | lag-long | 2-pods | orphan, dup | orphan, dup | orphan, dup | orphan, dup | orphan, dup | orphan, dup | orphan, dup |
| gen/uid | consistent | none | ok | ok | ok | ok | ok | ok | ok |
| gen/uid | consistent | lost | orphan | orphan | orphan | ok | orphan | ok | ok |
| gen/uid | consistent | crash | orphan | orphan | orphan | ok | orphan | ok | ok |
| gen/uid | consistent | patch-fail | orphan | ok | ok | ok | ok | ok | ok |
| gen/uid | consistent | 2-pods | orphan | orphan | orphan | orphan | orphan | orphan | orphan |
| gen/uid | lag-short | none | ok | ok | ok | ok | ok | ok | ok |
| gen/uid | lag-short | lost | orphan | orphan | orphan | orphan | orphan | ok | ok |
| gen/uid | lag-short | crash | orphan | orphan | orphan | orphan | orphan | ok | ok |
| gen/uid | lag-short | patch-fail | orphan | ok | ok | ok | ok | ok | ok |
| gen/uid | lag-short | 2-pods | orphan | orphan | orphan | orphan | orphan | orphan | orphan |
| gen/uid | lag-long | none | orphan | orphan | orphan | orphan | ok | ok | ok |
| gen/uid | lag-long | lost | orphan | orphan | orphan | orphan | orphan | ok | ok |
| gen/uid | lag-long | crash | orphan | orphan | orphan | orphan | orphan | ok | ok |
| gen/uid | lag-long | patch-fail | orphan | orphan | orphan | orphan | ok | ok | ok |
| gen/uid | lag-long | 2-pods | orphan | orphan | orphan | orphan | orphan | orphan | orphan |
