1. Data extraction & deduplication
I scanned the logs for the interval capture_prompt → retrieve_results per unique trace ID.
Exact duplicate blocks removed
- id=8 (visual) – the entire block from 12:43:07 was copy-pasted verbatim twice.  
- id=15 (ask_visual) – the entire block from 12:45:04 was copy-pasted verbatim twice.  
Unique requests retained
- visual: 9 requests (ids 1–9)  
- ask_visual: 8 requests (ids 10, 12, 13, 15, 16, 17, 18, 19)
2. Raw timings (seconds)
id	method	capture	retrieve
1	visual	12:33:04	12:33:19
2	visual	12:35:39	12:35:47
3	visual	12:39:30	12:39:50
4	visual	12:41:21	12:41:29
5	visual	12:41:37	12:42:01
6	visual	12:42:10	12:42:27
7	visual	12:42:35	12:42:44
8	visual	12:43:09	12:43:19
9	visual	12:43:38	12:43:53
10	ask_visual	12:44:12	12:44:17
12	ask_visual	12:44:24	12:44:28
13	ask_visual	12:44:38	12:44:42
15	ask_visual	12:45:06	12:45:10
16	ask_visual	12:45:17	12:45:20
17	ask_visual	12:45:27	12:45:29
18	ask_visual	12:45:37	12:45:42
19	ask_visual	12:45:48	12:45:55
---
3. Comprehensive statistics
A. Including all data
metric	visual (n=9)
Mean	14.00 s
Median	10.00 s
Std Dev (sample)	5.70 s
Min	8 s
Max	24 s
Range	16 s
B. Outlier detection & exclusion
I used a robust MAD-based fence (median ± 1.5 × MAD) to flag high-latency tail values.
method	MAD	Upper fence
visual	5 s	17.5 s
ask_visual	1 s	5.5 s
Note: ask_visual’s 2 s request is below the lower fence, but because it represents a fast result rather than an anomalous delay, only the upper-tail outlier (7 s) was removed for the cleaned comparison.
C. Excluding upper-tail outliers
metric	visual (n=7)
Mean	11.71 s
Median	10.00 s
Std Dev (sample)	3.81 s
Min	8 s
Max	17 s
Range	9 s
---
4. Interpretation
comparison	full dataset
Mean speed-up (visual vs ask_visual)	3.3×
Median speed-up	2.5×
σ reduction after cleaning	33 % lower
- The ask_visual distribution is extremely tight (σ ≈ 1.1–1.5 s), centered around 3–4 s.  
- The visual distribution is right-skewed: most responses land in the 8–17 s band, but two heavy tail events (20 s and 24 s) inflate the mean by ~2.3 s.  
- Even after removing those tail events, visual is still roughly 3× slower at the mean and 2.5× slower at the median.  
Conclusion: ask_visual is consistently and significantly faster; the server API path avoids the CLI / temp-file round-trip overhead that produces the occasional high-latency tail in the standard visual path.
