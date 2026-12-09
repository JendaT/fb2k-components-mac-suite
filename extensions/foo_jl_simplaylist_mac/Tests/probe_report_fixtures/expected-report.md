# Open-path timings: fixture

Matrix: full. Launches used: 13. Attempts left out: 2.
A mark costs 21.0 ns (median).
Load average before a launch: 2.0 median, 9.0 highest. Refresh rate: not recorded.
Screens: not recorded in 13 launches, by a probe from before the screen notes.
Mount stat before a launch: 3.50 ms median, 3.50 ms highest.
The music mount was absent before 1 launches: their art rows mean nothing.
The music mount didn't answer a stat in time before 1 launches: their art rows may have run with it not answering.
First paint with the window occluded: 14 of 14 trials.

Times in ms, median / min. Cold columns count from loadView (D10), switch columns from switch_req. Every trial counts, whatever its flags say, but for a cold one whose first rebuild was on another playlist, which counts in no number. A cold trial stops at the host's own switch away, if there is one (D46): nothing after it counts. (2 of 3) beside a number: it comes from only that many of the cell's samples.

## 10k, anchor mid (10000 tracks, position 2249)

| Row | cold OS | cold app | first visit | revisit |
|---|---|---|---|---|
| Samples | - | 1 | - | - |
| Host switched away | - | 0 of 1 | - | - |
| First rebuild elsewhere | - | 0 of 1 | - | - |
| Cache | - | miss 1 (label miss) | - | - |
| Completion | - | sync merge 1 | - | - |
| First paint at the anchor | - | 1 of 1 | - | - |
| Groups | - | 1000 | - | - |
| Anchor shift, rows | - | 0 | - | - |
| Anchor shift, px | - | 0 | - | - |
| Art requests | - | 0 | - | - |
| Moved after the first draw, rows, most | - | 0 | - | - |
| Moved after the first draw, px at the same top, most | - | 0 | - | - |
| First paint | - | 110.0 / 110.0 | - | - |
| Positioned paint | - | 110.0 / 110.0 | - | - |
| Grouped paint (target under 100) | - | 110.0 / 110.0 | - | - |
| Visible art (target under 300) | - | 110.0 / 110.0 | - | - |
| Full detection | - | 438.0 / 438.0 | - | - |
| Launch to loadView (p_starttime) | - | 2000.0 / 2000.0 | - | - |
| First paint from p_starttime | - | 2110.0 / 2110.0 | - | - |
| Grouped paint from p_starttime | - | 2110.0 / 2110.0 | - | - |
| Visible art from p_starttime | - | 2110.0 / 2110.0 | - | - |
| Full detection from p_starttime | - | 2438.0 / 2438.0 | - | - |
| Unaccounted before first paint | - | 19.0 / 19.0 | - | - |
| Rebuild, whole | - | 178.0 / 178.0 | - | - |
| Anchor read | - | 1.0 / 1.0 | - | - |
| Handle copy | - | 2.0 / 2.0 | - | - |
| Cache read | - | 1.0 / 1.0 | - | - |
| Cache: file read | - | 0.5 / 0.5 | - | - |
| Sync detection | - | 50.0 / 50.0 | - | - |
| Sync path, whole | - | 74.0 / 74.0 | - | - |
| Durations | - | 10.0 / 10.0 | - | - |
| Group apply | - | 10.0 / 10.0 | - | - |
| First draw | - | 10.0 / 10.0 | - | - |
| Background wait | - | 1.0 / 1.0 | - | - |
| Background detection | - | 300.0 / 300.0 | - | - |
| Hop back to main | - | 10.0 / 10.0 | - | - |
| Merge on main | - | 40.0 / 40.0 | - | - |
| Perturbed | - | 1 of 1 | - | - |
| Timed out or unfinished | - | 0 of 1 | - | - |
| Load average, 1 min, highest | - | 2.5 | - | - |

## 10k, anchor deep (10000 tracks, position 8000)

| Row | cold OS | cold app | first visit | revisit |
|---|---|---|---|---|
| Samples | 2 | 2 | - | 2 |
| Host switched away | 0 of 2 | 0 of 2 | - | - |
| First rebuild elsewhere | 0 of 2 | 0 of 2 | - | - |
| Cache | miss 2 (label miss) | miss 2 (label miss) | - | miss 2 (label miss) |
| Completion | sync merge 2 | sync merge 2 | - | sync merge 2 |
| First paint at the anchor | 0 of 2 FLAG | 0 of 2 FLAG | - | 2 of 2 |
| Groups | 1000 | 1000 | - | 1000 |
| Anchor shift, rows | 0 | 0 | - | 0 |
| Anchor shift, px | 0 | 0 | - | 0 |
| Art requests | 3 | 3 | - | 0 |
| Moved after the first draw, rows, most | 8000 | 8000 | - | 0 |
| Moved after the first draw, px at the same top, most | 0 | 0 | - | 0 |
| First paint | 160.0 / 150.0 | 120.0 / 110.0 | - | 250.0 / 240.0 |
| Positioned paint | 210.0 / 200.0 | 170.0 / 160.0 | - | 250.0 / 240.0 |
| Grouped paint (target under 100) | 540.0 / 530.0 | 500.0 / 490.0 | - | 710.0 / 700.0 |
| Visible art (target under 300) | 750.0 / 740.0 | 710.0 / 700.0 | - | 910.0 / 900.0 |
| Full detection | 488.0 / 478.0 | 448.0 / 438.0 | - | 477.0 / 467.0 |
| Launch to loadView (p_starttime) | 2000.0 / 2000.0 | 2000.0 / 2000.0 | - | - |
| First paint from p_starttime | 2160.0 / 2150.0 | 2120.0 / 2110.0 | - | - |
| Grouped paint from p_starttime | 2540.0 / 2530.0 | 2500.0 / 2490.0 | - | - |
| Visible art from p_starttime | 2750.0 / 2740.0 | 2710.0 / 2700.0 | - | - |
| Full detection from p_starttime | 2488.0 / 2478.0 | 2448.0 / 2438.0 | - | - |
| Unaccounted before first paint | 19.0 / 19.0 | 19.0 / 19.0 | - | 30.0 / 30.0 |
| Host callbacks in the switch | - | - | - | 20.0 / 20.0 |
| Rebuild, whole | 129.0 / 119.0 | 89.0 / 79.0 | - | 210.0 / 200.0 |
| Outgoing save | - | - | - | 4.0 / 4.0 |
| Anchor read | 1.0 / 1.0 | 1.0 / 1.0 | - | 1.0 / 1.0 |
| Handle copy | 2.0 / 2.0 | 2.0 / 2.0 | - | 2.0 / 2.0 |
| Cache read | 1.0 / 1.0 | 1.0 / 1.0 | - | 1.0 / 1.0 |
| Cache: file read | 0.5 / 0.5 | 0.5 / 0.5 | - | 0.5 / 0.5 |
| Sync detection | 100.0 / 90.0 | 60.0 / 50.0 | - | 60.0 / 50.0 |
| Sync path, whole | 124.0 / 114.0 | 84.0 / 74.0 | - | 84.0 / 74.0 |
| Durations | 10.0 / 10.0 | 10.0 / 10.0 | - | 10.0 / 10.0 |
| Group apply | 10.0 / 10.0 | 10.0 / 10.0 | - | 10.0 / 10.0 |
| Deferred restore | 5.0 / 5.0 | 5.0 / 5.0 | - | - |
| First draw | 10.0 / 10.0 | 10.0 / 10.0 | - | 10.0 / 10.0 |
| Background wait | 1.0 / 1.0 | 1.0 / 1.0 | - | 1.0 / 1.0 |
| Background detection | 300.0 / 300.0 | 300.0 / 300.0 | - | 300.0 / 300.0 |
| Hop back to main | 10.0 / 10.0 | 10.0 / 10.0 | - | 10.0 / 10.0 |
| Merge on main | 40.0 / 40.0 | 40.0 / 40.0 | - | 40.0 / 40.0 |
| Perturbed | 0 of 2 | 0 of 2 | - | 0 of 2 |
| Timed out or unfinished | 0 of 2 | 0 of 2 | - | 0 of 2 |
| Load average, 1 min, highest | 2.5 | 2.5 | - | 2.5 |

## 50k, anchor none (50000 tracks)

| Row | cold OS | cold app | first visit | revisit |
|---|---|---|---|---|
| Samples | - | 1 | - | - |
| Host switched away | - | 0 of 1 | - | - |
| First rebuild elsewhere | - | 0 of 1 | - | - |
| Cache | - | miss 1 (label miss) | - | - |
| Completion | - | async 1 | - | - |
| Groups | - | 6000 | - | - |
| Anchor shift, rows | - | 0 | - | - |
| Anchor shift, px | - | 0 | - | - |
| Art requests | - | 0 | - | - |
| Moved after the first draw, rows, most | - | 0 | - | - |
| Moved after the first draw, px at the same top, most | - | 0 | - | - |
| First paint | - | 50.0 / 50.0 | - | - |
| Positioned paint | - | 50.0 / 50.0 | - | - |
| Grouped paint (target under 100) | - | 950.0 / 950.0 | - | - |
| Visible art (target under 300) | - | 1200.0 / 1200.0 | - | - |
| Full detection | - | 900.0 / 900.0 | - | - |
| Launch to loadView (p_starttime) | - | 3000.0 / 3000.0 | - | - |
| First paint from p_starttime | - | 3050.0 / 3050.0 | - | - |
| Grouped paint from p_starttime | - | 3950.0 / 3950.0 | - | - |
| Visible art from p_starttime | - | 4200.0 / 4200.0 | - | - |
| Full detection from p_starttime | - | 3900.0 / 3900.0 | - | - |
| Unaccounted before first paint | - | 19.0 / 19.0 | - | - |
| Rebuild, whole | - | 19.0 / 19.0 | - | - |
| Anchor read | - | 1.0 / 1.0 | - | - |
| Handle copy | - | 6.0 / 6.0 | - | - |
| Cache read | - | 1.0 / 1.0 | - | - |
| Cache: file read | - | 1.0 / 1.0 | - | - |
| Durations | - | 30.0 / 30.0 | - | - |
| First draw | - | 10.0 / 10.0 | - | - |
| Background wait | - | 1.0 / 1.0 | - | - |
| Background detection | - | 789.0 / 789.0 | - | - |
| Hop back to main | - | 10.0 / 10.0 | - | - |
| Merge on main | - | 50.0 / 50.0 | - | - |
| Perturbed | - | 0 of 1 | - | - |
| Timed out or unfinished | - | 0 of 1 | - | - |
| Load average, 1 min, highest | - | 2.5 | - | - |

## 50k, anchor mid (50000 tracks, position 2249)

| Row | cold OS | cold app | first visit | revisit |
|---|---|---|---|---|
| Samples | 1 | - | 1 | - |
| Host switched away | 1 of 1 | - | - | - |
| First rebuild elsewhere | 0 of 1 | - | - | - |
| Cache | miss 1 (label miss) | - | none 1 (label miss) | - |
| Completion | n/a | - | - | - |
| First paint at the anchor | 1 of 1 | - | - | - |
| Groups | - | - | - | - |
| Anchor shift, rows | - | - | - | - |
| Anchor shift, px | - | - | - | - |
| Art requests | - | - | 0 | - |
| Moved after the first draw, rows, most | n/a | - | - | - |
| Moved after the first draw, px at the same top, most | n/a | - | - | - |
| First paint | 410.0 / 410.0 | - | - | - |
| Positioned paint | 410.0 / 410.0 | - | - | - |
| Grouped paint (target under 100) | 410.0 / 410.0 | - | - | - |
| Visible art (target under 300) | n/a | - | - | - |
| Last art answer | n/a | - | - | - |
| Full detection | n/a | - | - | - |
| Host's switch away, from loadView | 430.0 / 430.0 | - | - | - |
| Launch to loadView (p_starttime) | 2000.0 / 2000.0 | - | - | - |
| First paint from p_starttime | 2410.0 / 2410.0 | - | - | - |
| Grouped paint from p_starttime | 2410.0 / 2410.0 | - | - | - |
| Visible art from p_starttime | n/a | - | - | - |
| Full detection from p_starttime | n/a | - | - | - |
| Unaccounted before first paint | 79.0 / 79.0 | - | - | - |
| Host callbacks in the switch | - | - | 20.0 / 20.0 | - |
| Rebuild, whole | 319.0 / 319.0 | - | - | - |
| Anchor read | 1.0 / 1.0 | - | - | - |
| Handle copy | 2.0 / 2.0 | - | - | - |
| Cache read | 1.0 / 1.0 | - | - | - |
| Cache: file read | 0.5 / 0.5 | - | - | - |
| Sync detection | 200.0 / 200.0 | - | - | - |
| Sync path, whole | 314.0 / 314.0 | - | - | - |
| Durations | 100.0 / 100.0 | - | - | - |
| Group apply | 10.0 / 10.0 | - | - | - |
| First draw | 10.0 / 10.0 | - | - | - |
| Perturbed | 0 of 1 | - | 0 of 1 | - |
| Timed out or unfinished | 0 of 1 | - | 1 of 1 | - |
| Load average, 1 min, highest | 2.5 | - | 2.5 | - |

n/a in a cold column: the host's switch or a first rebuild elsewhere left that sample without it (D46). Full detection and visible art for this target and anchor are in the first visit column.

## 50k, anchor deep (50000 tracks, position 40000)

| Row | cold OS | cold app | first visit | revisit |
|---|---|---|---|---|
| Samples | - | - | 2 | - |
| Cache | - | - | miss 2 (label miss) | - |
| Completion | - | - | sync merge 2 | - |
| First paint at the anchor | - | - | 2 of 2 | - |
| Groups | - | - | 1000 | - |
| Anchor shift, rows | - | - | 0 | - |
| Anchor shift, px | - | - | 0 | - |
| Art requests | - | - | 0 | - |
| Moved after the first draw, rows, most | - | - | 0 | - |
| Moved after the first draw, px at the same top, most | - | - | 0 | - |
| First paint | - | - | 250.0 / 240.0 | - |
| Positioned paint | - | - | 250.0 / 240.0 | - |
| Grouped paint (target under 100) | - | - | 710.0 / 700.0 | - |
| Visible art (target under 300) | - | - | 910.0 / 900.0 | - |
| Full detection | - | - | 477.0 / 467.0 | - |
| Unaccounted before first paint | - | - | 30.0 / 30.0 | - |
| Host callbacks in the switch | - | - | 20.0 / 20.0 | - |
| Rebuild, whole | - | - | 210.0 / 200.0 | - |
| Outgoing save | - | - | 4.0 / 4.0 | - |
| Anchor read | - | - | 1.0 / 1.0 | - |
| Handle copy | - | - | 2.0 / 2.0 | - |
| Cache read | - | - | 1.0 / 1.0 | - |
| Cache: file read | - | - | 0.5 / 0.5 | - |
| Sync detection | - | - | 60.0 / 50.0 | - |
| Sync path, whole | - | - | 84.0 / 74.0 | - |
| Durations | - | - | 10.0 / 10.0 | - |
| Group apply | - | - | 10.0 / 10.0 | - |
| First draw | - | - | 10.0 / 10.0 | - |
| Background wait | - | - | 1.0 / 1.0 | - |
| Background detection | - | - | 300.0 / 300.0 | - |
| Hop back to main | - | - | 10.0 / 10.0 | - |
| Merge on main | - | - | 40.0 / 40.0 | - |
| Perturbed | - | - | 0 of 2 | - |
| Timed out or unfinished | - | - | 0 of 2 | - |
| Load average, 1 min, highest | - | - | 2.5 | - |

## p4, anchor saved (8557 tracks, position 7000)

| Row | cold OS | cold app | first visit | revisit |
|---|---|---|---|---|
| Samples | 2 | - | - | - |
| Host switched away | 2 of 2 | - | - | - |
| First rebuild elsewhere | 0 of 2 | - | - | - |
| Cache | miss 2 (label any/miss) | - | - | - |
| Completion | n/a | - | - | - |
| First paint at the anchor | 1 of 1 | - | - | - |
| Groups | - | - | - | - |
| Anchor shift, rows | - | - | - | - |
| Anchor shift, px | - | - | - | - |
| Art requests | - | - | - | - |
| Moved after the first draw, rows, most | n/a | - | - | - |
| Moved after the first draw, px at the same top, most | n/a | - | - | - |
| First paint | 380.0 / 380.0 (1 of 2) | - | - | - |
| Positioned paint | 380.0 / 380.0 (1 of 2) | - | - | - |
| Grouped paint (target under 100) | n/a | - | - | - |
| Visible art (target under 300) | n/a | - | - | - |
| Last art answer | n/a | - | - | - |
| Full detection | n/a | - | - | - |
| Host's switch away, from loadView | 375.0 / 350.0 | - | - | - |
| Launch to loadView (p_starttime) | 2000.0 / 2000.0 | - | - | - |
| First paint from p_starttime | 2380.0 / 2380.0 (1 of 2) | - | - | - |
| Grouped paint from p_starttime | n/a | - | - | - |
| Visible art from p_starttime | n/a | - | - | - |
| Full detection from p_starttime | n/a | - | - | - |
| Unaccounted before first paint | 49.0 / 49.0 (1 of 2) | - | - | - |
| Rebuild, whole | 319.0 / 319.0 | - | - | - |
| Anchor read | 1.0 / 1.0 | - | - | - |
| Handle copy | 2.0 / 2.0 | - | - | - |
| Cache read | 1.0 / 1.0 | - | - | - |
| Cache: file read | 0.5 / 0.5 | - | - | - |
| Sync detection | 200.0 / 200.0 | - | - | - |
| Sync path, whole | 314.0 / 314.0 | - | - | - |
| Durations | 100.0 / 100.0 | - | - | - |
| Group apply | 10.0 / 10.0 | - | - | - |
| First draw | 10.0 / 10.0 | - | - | - |
| Perturbed | 0 of 2 | - | - | - |
| Timed out or unfinished | 0 of 2 | - | - | - |
| Load average, 1 min, highest | 2.5 | - | - | - |

n/a in a cold column: the host's switch or a first rebuild elsewhere left that sample without it (D46). Full detection and visible art come from a first visit, and this table has no first visit samples, so there is no number for them here.

## p2, anchor saved (9699 tracks)

| Row | cold OS | cold app | first visit | revisit |
|---|---|---|---|---|
| Samples | 1 | 1 | - | - |
| Host switched away | 0 of 1 | 0 of 1 | - | - |
| First rebuild elsewhere | 1 of 1 | 1 of 1 | - | - |
| Cache | none 1 (label miss) | none 1 (label miss) | - | - |
| Completion | n/a | n/a | - | - |
| Groups | - | - | - | - |
| Anchor shift, rows | - | - | - | - |
| Anchor shift, px | - | - | - | - |
| Art requests | - | - | - | - |
| Moved after the first draw, rows, most | n/a | n/a | - | - |
| Moved after the first draw, px at the same top, most | n/a | n/a | - | - |
| First paint | n/a | n/a | - | - |
| Positioned paint | n/a | n/a | - | - |
| Grouped paint (target under 100) | n/a | n/a | - | - |
| Visible art (target under 300) | n/a | n/a | - | - |
| Last art answer | n/a | n/a | - | - |
| Full detection | n/a | n/a | - | - |
| First paint from p_starttime | n/a | n/a | - | - |
| Grouped paint from p_starttime | n/a | n/a | - | - |
| Visible art from p_starttime | n/a | n/a | - | - |
| Full detection from p_starttime | n/a | n/a | - | - |
| Unaccounted before first paint | n/a | n/a | - | - |
| Durations | n/a | n/a | - | - |
| Perturbed | 0 of 1 | 0 of 1 | - | - |
| Timed out or unfinished | 0 of 1 | 0 of 1 | - | - |
| Load average, 1 min, highest | 2.5 | 2.5 | - | - |

n/a in a cold column: the host's switch or a first rebuild elsewhere left that sample without it (D46). Full detection and visible art come from a first visit, and this table has no first visit samples, so there is no number for them here.

## cached, anchor saved (1968 tracks, position 775)

| Row | cold OS | cold app | first visit | revisit |
|---|---|---|---|---|
| Samples | - | 2 | - | - |
| Host switched away | - | 0 of 2 | - | - |
| First rebuild elsewhere | - | 0 of 2 | - | - |
| Cache | - | hit 1, miss 1 (label hit) FLAG | - | - |
| Completion | - | sync full 1, validate 1 | - | - |
| First paint at the anchor | - | 2 of 2 | - | - |
| Groups | - | 233 | - | - |
| Anchor shift, rows | - | 0 | - | - |
| Anchor shift, px | - | 0 | - | - |
| Art requests | - | 0 | - | - |
| Moved after the first draw, rows, most | - | 0 | - | - |
| Moved after the first draw, px at the same top, most | - | 0 | - | - |
| First paint | - | 60.0 / 30.0 | - | - |
| Positioned paint | - | 60.0 / 30.0 | - | - |
| Grouped paint (target under 100) | - | 60.0 / 30.0 | - | - |
| Visible art (target under 300) | - | 150.0 / 90.0 | - | - |
| Full detection | - | 87.0 / 62.0 | - | - |
| Launch to loadView (p_starttime) | - | 2000.0 / 2000.0 | - | - |
| First paint from p_starttime | - | 2060.0 / 2030.0 | - | - |
| Grouped paint from p_starttime | - | 2060.0 / 2030.0 | - | - |
| Visible art from p_starttime | - | 2150.0 / 2090.0 | - | - |
| Full detection from p_starttime | - | 2087.0 / 2062.0 | - | - |
| Unaccounted before first paint | - | 13.0 / 11.0 | - | - |
| Rebuild, whole | - | 35.0 / 7.0 | - | - |
| Anchor read | - | 1.0 / 1.0 | - | - |
| Handle copy | - | 1.5 / 1.0 | - | - |
| Cache read | - | 6.0 / 4.0 | - | - |
| Cache: file read | - | 1.0 / 1.0 | - | - |
| Cache: parse | - | 1.0 / 1.0 | - | - |
| Cache: validate | - | 3.5 / 1.0 | - | - |
| Cache: apply | - | 1.0 / 1.0 | - | - |
| Sync detection | - | 50.0 / 50.0 | - | - |
| Sync path, whole | - | 53.0 / 53.0 | - | - |
| Restore before the first draw | - | 1.0 / 1.0 | - | - |
| First draw | - | 10.0 / 10.0 | - | - |
| Background detection | - | 100.0 / 100.0 | - | - |
| Hop back to main | - | 4.0 / 4.0 | - | - |
| Perturbed | - | 0 of 2 | - | - |
| Timed out or unfinished | - | 0 of 2 | - | - |
| Load average, 1 min, highest | - | 2.5 | - | - |

## Flags

- 10k-deep r1 app, trial 0 (cold 10k): the view moved after its first draw, on a list with an anchor: 8000 rows, 0.00 px
- 10k-deep r1 os, trial 0 (cold 10k): the view moved after its first draw, on a list with an anchor: 8000 rows, 0.00 px
- 10k-deep r2 app, trial 0 (cold 10k): the view moved after its first draw, on a list with an anchor: 8000 rows, 0.00 px
- 10k-deep r2 os, trial 0 (cold 10k): the view moved after its first draw, on a list with an anchor: 8000 rows, 0.00 px
- 10k-mid r1 app: art loads were still out 60 s after the plan's end, so it quit with them running
- 10k-mid r1 app: a recheck was still out 3 s after its abort at the plan's end, so it quit with one in the host
- 10k-mid r1 app: 5 events dropped
- 10k-mid r1 app: the event ring wrapped, so an entry may be torn
- 10k-mid r1 app: prefs frames
- 10k-mid r1 app, trial 0 (cold 10k): perturbed: h_metadb 1, orphan_sweep 1, rebuilds 2
- 10k-mid r1 app, trial 1 (switch 50k): timeout
- 10k-mid r1 app, trial 1 (switch 50k): the window was ordered front
- 10k-mid r1 app, trial 1 (switch 50k): no visible paint
- cached-saved r2 app, trial 0 (cold cached): cache miss, label hit
- p2-saved r1 app, trial 0 (cold p2): the first rebuild wasn't on the target, the host's switch came first
- p2-saved r1 os, trial 0 (cold p2): the first rebuild wasn't on the target, with no switch from the host before it
- p4-saved r2 os, trial 0 (cold p4): no paint on the target before the host's switch
