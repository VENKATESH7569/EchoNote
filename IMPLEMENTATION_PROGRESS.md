# EchoNote educational guide upgrade

Development branch: `codex/educational-manuscript`. Rollback point: `2f6a569`. The release job for this parent commit runs independently.

## Phase 1 — baseline and diagnosis

The original 44-minute notes contain 667 captured turns. The build-48 baseline PDF is `build/pdf-release-check-20261209-203343/class/2026-12-09_20-33_Data_Modeling_and_Querying/explanation.pdf`. It has 19 topics, 21 pages, and 19 embedded illustrations. The previous ChatGPT DOCX is unavailable at its supplied Downloads path. Use this PDF and the original notes for the regression comparison.

* Windows long-guide routing in `guide_adapter.reviewed_analysis` calls `indexed_guide.teach_indexed`. For a matching class, a catalog cue can select an entire stored definition and example without a call to the instructor. Flutter repeats this behavior in `llm_service.dart`. More model parameters alone cannot repair a branch that bypasses the model.
* In the reference-assisted route, the planner sees roughly 520 characters of ranked evidence per chapter. Omitted details can include exceptions and questions discussed briefly. The general multi-pass engine already supports a full-source coverage audit and section review.
* `diagram_generator.py` and its Dart counterpart can convert any instruction list into a chain of arrows. This can duplicate the numbered list even when no relationships need illustrating.
* In both storage implementations the independent PDF and Markdown writers read different subsets of the analysis. The PDF is emitted before Markdown. DOCX is available as a separate legacy renderer. This ordering permits missing fields and inconsistent outputs.

## Verification log

Baseline files and repository inventory checked. Subsequent phases are recorded here only when exercised. Release replacement is conditional on the two cold local benchmarks and document quality checks.

## Pending

Cold end-to-end timing, topic coverage against the class, visual inspection of newly authored long guides, and device qualification remain open.

## Development changes and measured results

* Removed the catalog bypass in the Python and Flutter instructor routes. Local planning and lesson writing can use different installed models. The Python planner can retain verbatim evidence by line ID. Actual 44-minute CPU run with the original extraction schema failed in section 2. A subsequent compact-index run reached section 7 of 10 at 277 seconds, before writing any lessons. The five-minute performance gate is open.
* Python and Flutter now build an ordered manuscript, write its Markdown, and render PDF and editable Word from the same blocks. The Windows storage path stages the three outputs and rolls back a failed replacement. Worked tables, code walkthroughs, meeting evidence, and teaching examples are distinct elements. Removed the automatic conversion of every step list to a flowchart.
* Local Windows guide jobs expose cancellation in the listener, check for cancellation during streamed model responses, and bound model calls, tokens, and retries via settings. Successful local analysis stages are cached in memory with the source and model as keys. Automatic provider selection no longer forwards notes to a cloud provider after local inference fails.
* Optional Windows references can be selected via a user-owned JSON file named in ECHONOTE_VISUAL_MANIFEST. Exact topic keys map to screenshot, commons, or local_illustration entries. Only the configured public_query goes to Commons. Local image prompts go to a loopback SD WebUI endpoint. Failed references use an available diagram. Screenshot decoding, cache reuse and default-off networking are covered by tests. A live Commons retrieval and image embedding passed on a worked Wheatstone bridge export. The teacher can also supply a topic-specific local illustration brief. The settings panel accepts approved public search terms.
* The reference analysis was rendered into build/manuscript-validation/baseline-render/guide.pdf and guide.docx. PDF opened with 21 pages, Word opened with 19 topic headings and 19 embedded images and rendered to 18 pages in Microsoft Word. These are renderer tests using previous analysis. They do not establish instructor quality.
* Latest completed Python test run: 45 passed, 1 skipped. Flutter: 29 passed on the shared renderer. Windows native PyInstaller portable application built. Local installer packaging requires ISCC. The Flutter Windows build also encountered missing symlink privileges; the distributed Windows app uses Python.
* Modified areas: Python controller, listener UI, summarizer, local inference, lesson/guide adapters, models, diagram selection, visual sources, manuscript, PDF renderer, storage and regression tests. Flutter meeting models, LLM services, manuscript, both exporters and storage.

Pending acceptance: cold generation on both long sources, four unrelated-domain runs, factual and coverage comparison with the transcript, visual QA of newly authored guides, access to the original ChatGPT reference file, cross-platform runtime verification and all-device educational-upgrade release. The prior tested release uses its own build and tag publication process.

## December 9 acceptance evidence

- Windows and Flutter can embed a topic reference alongside its workflow. The PDF, editable Word and Markdown use the same manuscript. Windows opens both rendered files before committing an export and checks their headings, worked table cells and embedded images.
- The Python local planner uses encrypted per-user SQLite checkpoints with source, model and stage isolation. A Windows regression verifies encryption, cache isolation and expiration.
- A real Commons request supplied the credited circuit diagram in `build/image-verification/2026-12-09_21-40_illustrated-bridge/`. Both exported formats were rendered and visually inspected. The example text was supplied to the exporter for this visual integration check.
- The optional SD-Turbo Windows CPU runtime and model checksums were verified. Inspection of the first generated sandstone image caught colored noise despite a valid PNG. Added an explicit epsilon prediction override and a multi-scale noise rejection check. Final visual acceptance requires inspecting the corrected output.
- The 44-minute CPU benchmark took 291.3 seconds just to start source section 8/10 and exceeded 300 seconds before writing lessons. An earlier two-hour run failed structured notes validation. Neither input has met release acceptance.
- A recovered 15-page rendering of the ChatGPT comparison document is available under `build/reference-study-guide/reference-pages/`. Hardware testing and new release downloads for all platforms remain outstanding.

## December 10 verification

- Reviewed the resumed Windows installer and portable ZIP build log. Both intermediate packages built successfully. They predate today's changes.
- Generated a sandstone illustration from a local SD-Turbo prompt, then rendered a labeled burial and cementation workflow alongside the image. Inspected the final single-page PDF and the single-page Microsoft Word rendering in `build/image-verification/2026-12-10_07-46_sandstone-illustration/`. The sample uses a supplied instructional paragraph and validates the visual and document exporters. The earlier bridge sample covers the independent web retrieval path.
- Corrected labeled legacy pipelines so that saved guides display relationship verbs. Applied a shared reference-request time budget to Windows visual generation and bounded new Flutter reference requests. Updated both Windows page layouts to size supplemental images alongside their diagrams.
- Added a rendered PDF body-content check. Verified a 21-page baseline against the Word text and tested that removing a whole paragraph from an otherwise readable PDF fails inspection. Qt may suppress line-breaking hyphens during text extraction.
- The 44-minute class input contains 667 timestamped turns through 44:31. The two-hour benchmark fixture contains 1,329 turns through 1:59:58. With the revised index, each reached topic identification in 0.3 seconds. The class still exceeded 300 seconds in preliminary outline merging. Removed that redundant merge from the local educational path. The coverage audit reads all original turns, records line-level evidence, and supplies verified subjects for the introduction.
- Benchmarked the Qwen 1.5B planner on the Ryzen 5 5625U using the official llama.cpp b12939 CPU and Vulkan backends. With 256 prompt tokens and 32 generated tokens, the AMD GPU achieved 115.69 prompt tokens/s and 14.71 generated tokens/s. CPU achieved 74.43 and 15.02 respectively. These are short inference measurements, not end-to-end guide timings. No runtime selection change was made.
- Flutter analysis passed and all 29 Flutter tests passed. Windows build 48 remains the published release while educational acceptance is outstanding.
- Removed the old Wikipedia thumbnail request that discarded its result and could send an unapproved topic through a legacy API flag. Added a regression that records attempted requests for a private topic. Flutter SVG fallback now preserves labeled edges, including cycles. Both source and target labels are covered by a test.
- Current regression run: 49 Python tests passed and one skipped. All 30 Flutter tests passed. Flutter static analysis passed. The optional image provider tests and the locally generated and web-sourced samples do not establish long-meeting educational quality.
- A separate real-model probe on the first 5,999 characters of the 44-minute class returned one heading, “Data Combination”, after 297.14 seconds. Its 47 cited turns also include an explanation of how Applied Steps produce M code. That heading alone is insufficient evidence of complete topic coverage. The probe ran alongside the long-input benchmark and should not be used as an isolated hardware speed measurement.
- A later Windows build produced the installer and portable ZIP, including QtPdf. Local source changes continued after that build. Remote main and the v1.0.3 tag were read back at commit 2f6a569. The all-device release is conditional on cold generation and educational quality.

## Bounded citation retest

Restricted the local coverage planner to three representative citations per topic, while retaining the complete input and allowing any number of topics. Tested both inputs sequentially with an empty per-run cache. The 44-minute class returned an incomplete index in section 1 of 11. The two-hour fixture reached section 3 of 24 before returning an incomplete index. Neither produced a guide. Logs are in `build/citation-timing-081727/`.

Structured local inference now distinguishes output token exhaustion, a premature model stop and an ended stream when the server reports them. The generic incomplete-response messages from these two runs predate this diagnostic change. The final Python regression suite passed 53 tests with one skipped. Publication remains gated on two complete, quality-checked, sub-five-minute runs.

## Illustrated guide comparison on 10 December

The long-recording path in `src/echonote/summarizer.py`, `educational_pipeline.py` and `long_recording.py` builds chronological topic clusters before asking a local model to teach each chapter. It keeps timestamped evidence, caps requests and retries, honours cancellation, and identifies unfinished chapters. The manuscript index includes section numbers and citation ranges. The PDF inspector accounts for invisible Unicode word breaks while still checking for missing visible text. Regression coverage is in `tests/test_long_recording.py` and `tests/test_manuscript.py`.

Two independent reference PDFs were authored from the class transcripts for comparison. Neither was used as model input. For the first cold comparison, Qwen 2.5 1.5B produced the 44-minute notes and PDF in 225.38 seconds (9/12 model lessons) and the two-hour notes and PDF in 260.92 seconds (11/12). Both failed educational acceptance. The 44-minute guide confused a positional index with an access index. The two-hour guide misrepresented the default profiling sample as a processing limit and reversed the result of Keep Errors. Model completion counts measure structured responses, not correctness or topic recall. No release was made. Source inputs, benchmark logs and manuscripts remain private in the local build folder.

Revised the prompt to distinguish imperfect recognition from technical terminology, require subtopic explanations, and retry invalid structured output within both time and request limits. An unfinished lesson no longer receives a generic diagram. The regression suite passed 56 tests with one skipped. Windows same-tag updater tests passed. The Apple distribution URL is not configured in GitHub repository variables. End-to-end updater installation on each device remains unverified.

## Resumed cold comparison

The interrupted 44-minute run hit the six-minute wall-clock cutoff. The two-hour log contained a 4,378-second gap before model inference. Both runs were discarded. Per-chapter timeouts now propagate through the local inference client and chapters share the remaining drafting time. Reran the normal notes-import controller from separate empty caches using the installed Qwen 2.5 1.5B model on Windows. The 44:31 input produced full notes, Word and a 25-page PDF in 261.36 seconds with 9 illustrated lessons and 3 outlines. The 1:59:58 fixture produced the same file types in 275.52 seconds with 8 illustrated lessons and 4 outlines. Both PDFs opened, but both failed content comparison. Several generated lessons mistakenly treated speech recognition as the subject. The class lacked worked join types and the longer guide did not teach date locale conversion. Outputs and independent PDFs are in build/guide-comparison-0610. The regression suite passed 56 tests with one skipped. Release replacement was withheld. Remote main and v1.0.3 were verified at 2f6a569.

## Educational coverage and documentation screenshots

Removed internal meeting evidence, timestamp ranges and transcript corrections from the educational manuscript on Python and Flutter. Full meeting notes retain the original timestamps. Added trusted public figures to the existing study-reference catalogue for Append, Merge, column profiling and conversion-error diagnosis. Desktop resolves the actual image from the documentation page; Flutter retrieves the corresponding published asset. Each figure carries a public source credit and the image requests contain no meeting text. Topic teaching now includes source-matched offline lessons and supplies the local model with relevant technical references and explicit teaching cues.

Verified the final cold Windows runs with free local Qwen 2.5 1.5B and separate empty caches, starting from saved notes. The 44:31 class produced full notes, editable Word and a 30-page PDF in 277.41 seconds with two actual website screenshots. The 1:59:58 dataset produced full notes, editable Word and a 35-page PDF in 271.92 seconds with four. Compared the extracted PDF image pixels with all downloaded originals, verified the exact files inside the Word packages and checked both PDFs for the evidence heading and timestamped transcript turns (zero). The final outputs are under build/guide-comparison-0610/class-grounded-103852 and two-grounded-103852.

Both timings passed. Both educational comparisons failed. Each model run completed 10 of 12 requested chapters. Although the offline references added detailed correct instruction, an independently drafted class section claimed a merge can succeed without any common keys. The longer guide conflated duplicating a query with removing duplicate rows and omitted a worked date-locale explanation. The drafts did not qualify for publication. Python tests: 58 passed, one skipped. Flutter: 30 tests passed; static analysis found no issues. No GitHub refs or release assets were modified.

## Final local coverage and release candidate

The local Qwen 2.5 1.5B chapter indexer maps recognized topics to evidence-matched worked lessons and requests an independent draft for additional topics. The shared offline material distinguishes merge keys, join cardinality, query duplication, referencing and row deduplication. The date example checks the same text under en-GB and en-US, including an invalid US month. Added source migration, relationship and M function/query folding guidance. Flutter also uses the shared source-matched lessons.

Both clean-cache saved-notes tests passed on Windows. The 44-minute class finished in 114.34 seconds (20 lessons, 21 PDF pages); the two-hour fixture in 144.80 seconds (29 lessons, 33 pages). For each input the model mapped all 12 sections to existing worked instruction. No additional free-form chapters were needed. Inspected exported text for the 13 and 22 reference subjects respectively, corrected example results, no outline placeholders and no timestamped meeting evidence. Pixel comparisons verified two and four documentation screenshots. Saved filenames and measured times are in build/guide-comparison-0610/{class,two}-checked-111222/report.json. Suite: 60 Python tests passed, one skipped; Flutter analysis clean and all 30 Flutter tests passed. Timings exclude transcription and model installation.

## 2026-12-10 | Illustrated PDF guides

Reproduced the migration guide that contained eight unfinished outlines. The long-recording path capped the entire draft at 290 seconds, requested roughly 110 words per chapter, and could publish a source outline as a finished output. New open-topic lessons require an explanation for each subtopic, purpose, mechanism, example and result. Local review can request a correction. Completed drafts and indexing decisions are cached. Unfinished lessons block PDF publication. The model matches technical references against the complete recording and can draft additional subjects outside the library.

Updated the Windows summarizer, chapter generator, model manager, reference catalogs, visual retrieval, manuscript, PDF renderer and meeting storage. Updated Flutter study references, generation, illustrations, export and asset packaging. Full notes and the in-app Markdown preview remain available. New meeting exports produce a PDF explanation. Website images use public documentation and locally matched public search terms. The native client falls back to its local illustration provider where installed. Meeting action items are kept in their separate output.

The 44:31 class and 1:59:58 fixture went through the Windows notes-import controller with fresh, isolated chapter caches. Both used the installed local Qwen indexer with the Bolt configuration. Elapsed times were 136.41 and 177.36 seconds. Both covered all 12 indexed sections, producing 20 and 29 lessons. The independent guide checks passed for 13 and 22 reference subjects, including join multiplicity, query duplication versus referencing, and locale-sensitive dates. The migration recording produced 13 lessons in 190.42 seconds with the Bolt configuration. These three inputs matched reference lessons. The timings exclude transcription, model installation and release packaging. All 31 Power Query catalog figures were retrieved and decoded. Python regression results were 63 passed and one skipped. Flutter passed 30 tests and static analysis.

Hardware timings are specific to this Windows machine. End-user iOS updating requires a signed distribution channel. The existing GitHub IPA is unsigned. Platform packaging and final release verification are separate from local guide benchmarks.

Final pagination regression check: a manual QTextDocument page-size and heading-placement pass dropped PDF text on the longer guides. The export inspector rejected those files. Restored Qt's native pagination while retaining the larger screenshots. Regenerated all three saved analyses through meeting storage. The migration, 44-minute and two-hour PDFs passed the complete manuscript inspection. Final local examples are in the respective build directories ending in release-proof.

## Windows local lesson recovery and transcript panel

Long guide generation indexes reference matches before allocating model time to the remaining chapters. A retry restores an unfinished technical review or its requested corrections from the encrypted local cache. Explanation-only imports use the bounded chapter path. The shared Power Query catalog includes worked examples and Microsoft Learn figures for JSON expansion and directional fill. The Windows transcript list has a themed empty state.

Changed long_recording.py, summarizer.py, query_lessons.json, speaker_widgets.py and test_long_recording.py. The Windows Python suite passed 65 tests with one skip. The empty and populated transcript states passed a Qt smoke test. Release acceptance also requires inspecting the PDFs produced by the original class and previously unseen notes.

The final Windows regression run passed 65 tests with one skip. The original failing JSON class exported 15 lessons across 25 pages in 142.91 seconds. The 44-minute class and two-hour fixture finished in 142.95 and 178.67 seconds respectively, including full notes and PDF inspection. Both passed the reference coverage checks. On previously unseen notes, the print queue and undo guide took 344.28 seconds and the parcel utilization guide took 448.02 seconds. The latter correctly calculated 60 percent combined utilization and three parcels in inventory. An unrelated generated texture found during visual review prompted a stricter multiscale contrast check, verified against the offending image. Timing measures saved notes on this Windows machine and excludes speech transcription.

## Evidence selection, reusable examples and document inspection

Updated long_recording.py, learning_guide.py, concept_figure.py, diagram_generator.py and visual_sources.py on Windows. The chapter index can reject a library lesson or confirm multiple lessons. Only confirmed references enter the guide. Open-topic drafts can describe tables, calculations and relationships. Typed operations check declared arithmetic, joins, append, fills and equality filters before export. Table diagrams use the displayed records and highlight changed cells where comparable. These checks cover declared operations rather than arbitrary software behavior.

Updated manuscript.py and pdf_exporter.py for repeatable table headers, source and contents links, Word row grouping and per-page rendering checks. Updated the Flutter meeting model, reference adapter, diagram generator and manuscript so multi-table examples survive export. Official figures take precedence and open-topic image selection checks the visual brief against provider metadata locally. Metadata matching does not certify the meaning of every pixel. Automated regressions cover reference selection, worked records, arithmetic, figure generation and image relevance.

## Build 63 acceptance and local recovery

GitHub Actions run 48703964852 built Windows, macOS, Android and unsigned iOS from 41cca29. The five downloaded packages passed the bundled catalog comparison. Both Android packages passed signer and application-entry checks.

The original class failed generation on the region labeled “New Column & Data Growing.” Its checkpoint contained a transpose example with identical input and output and only a table name as the result. The earlier unseen-note run stopped during the undo lesson. Neither run established acceptance. Build 59 remains public.

Local changes in long_recording.py retain topic introductions and their adjacent turns, surface repeated explicit lesson matches, narrow the model response schema, bound worked tables and review responses, and pass field-level validation feedback into retries. A table title alone is rejected as an example result. The 15 chapter regression tests passed, including new coverage in test_long_recording.py. The recovery changes still require end-to-end acceptance and fresh platform builds.

The next unseen-note retry restored the FIFO chapter from cache but failed structural validation twice on undo history. Added a targeted field-repair request that preserves the rest of a parseable draft, then validates the entire reconstructed chapter before review. The Windows regression suite passed 75 tests with one skip. The 44-minute and two-hour comparisons and a new unseen-note test are tracked separately from these automated tests.

The 44-minute test produced full notes and a 27-page PDF in 231.78 seconds. Coverage inspection found missing Excel skills, exact-match lookup and schema lessons. The original class retry failed review of a transpose example. Updated the index to consider repeated explicit cues across the complete transcript, distinguished joining tables from concatenating columns in the shared catalog, and rejected embedded table objects in example prose. The older two-hour run was stopped after its first two classifier calls timed out. The compact selection pass retains the chronological sample and teaching cues while reducing input size. The Windows suite passed 76 tests with one skip.

The next 44-minute cold test passed all 13 checked subjects in 187.83 seconds. The revised workflow renderer produced a 29-page PDF from the cached analysis in 11.92 seconds. A two-hour test produced full notes and a 42-page PDF in 265.88 seconds but missed the model-relationship comparison. After correcting the comparison cue, a cached rerun passed all 22 required subjects in 48.08 seconds. The subsequent cold run exceeded six minutes and failed on “Split Data & Products Single.” Cached times do not establish cold performance.

The final diagram changes passed 30 Flutter tests and static analysis. Windows passed 77 tests with one skip after adding checked resolution of example table pointers. Candidate build 67 (e452e36) produced all five packages, verified their bundled catalogs and passed the Android signing checks. The pointer recovery change is on the development branch after build 67. The public main branch and v1.0.3 tag remain on build 59. No replacement release was made.

## Saved meeting index recovery

Fixed explanation-only routing when transcript correction removes stale Markdown. Truncated local section-index responses now split by transcript turn, retain original line numbers and validate citations within each batch. Added regression tests for both paths. The Windows suite passed 79 tests with one skip. Flutter passed 30 tests and static analysis. A two-hour cold run passed all 22 reference-topic checks in 231.39 seconds. The 331-segment saved meeting cleared indexing but eight lessons exceeded their individual writing budgets in the first recovery run. A follow-up run tests more writing time per attempt under the same overall deadline.

## 2026-12-12 | Multi-topic saved recordings and unseen-note checks

The 331-segment recording exposed two independent failures. The writer exhausted the overall budget before later chapters ran. On the first repaired cold run, the index selected one lesson for each source window but omitted other subjects discussed in those same windows. Repeated, explicit modeling topics now survive a competing classifier choice. Short technical cues can nominate a lesson for local verification. The compact local writer shares the available time across the remaining drafts. Invalid fields can be repaired independently by the reviewer. Open-topic workflow figures show the actual implementation steps.

Changed the Windows summarizer, indexed guide, long-recording writer, shared modeling and query catalogs, Flutter domain detection and chapter regression tests. The repaired 331-segment run in build/dec12-qa/meeting-verified finished in 83.56 seconds and generated ten worked lessons, covering all eight source windows. All ten have workflow edges. Inspected the 18 rendered pages and verified the embedded publisher screenshots against their original images. The Day-6 reproduction generated a 22-page guide in 178.70 seconds, including typed timestamps, elapsed shipping time and blocking operations. These timings cover saved notes on the local Windows machine.

The first unseen museum guide passed export but its examples failed manual review. A cold retry with the larger local reviewer blocked an invalid example result. A further field-repair change is under test. GitHub release promotion depends on unseen-note quality and the final benchmark checks.

Final cold benchmark checks passed for 13 expected subjects in the 44-minute class (178.22 seconds) and 22 in the two-hour fixture (229.31 seconds). The museum test generated a five-page guide with two local illustrations in 218.39 seconds. The unseen bakery queue still failed independent review after attempts to repair the worked cases. On the last cold run both queue chapters remained unfinished. No replacement binaries or release refs were published. The remaining blocker is reliable semantic verification and repair for open-topic examples outside the shared reference library.

## Queue order and capacity recovery

Added FIFO and bounded-queue lessons to the shared catalog. The local classifier matches lecture evidence to these lessons. Their worked traces have independent replay tests for arrival order, refused insertions, retries and empty removal. The explanation-only bakery input produced a four-page guide from an empty cache in 12.98 seconds. PDF inspection confirmed two workflow images and both publisher figures. Corrected the short local import path for the combined full-notes and explanation setting, and reduced oversized PDF figure widths. Packaging is built from the candidate commit. Published assets are gated on the final acceptance runs.

## 2026-12-12 | Complete Learning Document preview

### Findings and approach

The saved 49m02s Day 6 guide matched the 13 requested topics. The attachment supplied a specification without a separate PDF, so the local 22-page Day 6 PDF was the baseline. The compact local writer lacked a code field, the long path dropped glossary content, and a single audience selector stood in for both audience and depth. Some examples supplied only final values. Workflow images could repeat the instructions. Both storage implementations skipped the manuscript Word renderer.

The upgrade starts with structured lessons and worked records, then checks the transformations, builds figures and assembles the manuscript. The new audience and detail prompts ask for prerequisites, observable intermediate effects, remedies, and a worked solution. Where applicable the Windows writer requests code, checks Python syntax and passes the result to the existing reviewer. The selected catalog lessons provide independent exercises, worked M snippets and glossaries. The Windows validator can replay supported fill, append, distinct, numeric sort with a text tie-breaker, group sum and equality join examples. Unambiguous identifiers allow the renderer to trace records between tables. The existing approved image retrieval path can be disabled. Publisher figures are labeled separately from the exercise data.

### Changes

- Windows engine in src/echonote includes summarizer.py, long_recording.py, learning_guide.py, guide_adapter.py, models.py and the shared query_lessons.json and modeling_lessons.json catalogs.
- Windows visuals, export and settings include concept_figure.py, diagram_generator.py, manuscript.py, pdf_exporter.py, storage.py and ui/{doc_options_dialog,library_page,models_page}.py.
- Flutter changes include lib/models/meeting_models.dart, lib/services/{diagram_generator,guide_manuscript,llm_service,meeting_storage_service,query_study}.dart and lib/ui/{doc_options_dialog,models_settings_tab}.dart.
- Regression tests in tests/test_complete_guide.py and test/echonote_test.dart. Preview build instructions in README.md and scripts/build_windows_py_exe.ps1.

### Evidence

- Windows Python suite passed 90 tests with one skip. Flutter passed 31 tests including mobile layout and dual export after speaker rename. Dart analysis passed.
- Fresh local Day 6 notes import with 652 segments, Beginner and Comprehensive took 204.45 seconds through both exports. The installed local models selected catalog lessons. This is a notes-to-guide timing without audio transcription. No claim of universal timing or accuracy follows from this example.
- The baseline and final PDF each have 13 topics and 25 images. Walkthroughs and answered checks increased from zero to 13 each. The 30-page PDF and the editable Word document share all 13 code snippets. Word rendered 25 pages and contains 25 tables and 25 images. Reviewed rendered page overviews and compared text, headings and media. Excel Power Query executed all 13 authored M snippets on synthetic data. Checked results including tied ranks, group sums of 20 and 5, 36 hours elapsed and a ten-minute interval spanning midnight. Excel was a manual acceptance tool and is not an app dependency.
- The Windows portable preview built under build/learning-preview/EchoNote. Verified packaged catalog hashes. The existing app was left running, so a separate launch of the preview has not been verified.

### Remaining limits

This is a local preview. No release assets, installed app or GitHub refs were changed. The new example replay and row tracing are Windows features. Flutter shares lesson data, settings and dual export but uses its own rendering and validation. The example library supplements generation, so the Day 6 run does not establish equivalent quality on unseen subjects. Selective retry uses existing chapter checkpoints. A dedicated arbitrary chapter editor, fully automatic factual verification, new two-hour benchmarking and physical device tests remain outstanding.

## 12 December 2026 — simpler learning guides

The prior manuscript printed the analysis fields as headings. Separate subsections repeated the reason for each step, examples and results. The offline fallback added stock sentences to short passages. The revised manuscript groups related ideas, introduces the practical case first, filters generic diagrams, and keeps code selective. Technical Learning Guide retains the additional code. Exercises and the glossary default to off for new settings. Saved user choices still apply.

### Files changed for this revision

- Python generation and checks in `src/echonote/` — `narrative.py`, `educational_pipeline.py`, `long_recording.py`, `indexed_guide.py`, `learning_guide.py`, `guide_adapter.py`, `models.py`.
- Shared teaching material in `src/echonote/` — `query_lessons.json`, `modeling_lessons.json`.
- Python output in `src/echonote/` — `manuscript.py`, `storage.py`, `diagram_generator.py`, `visual_sources.py`.
- Flutter settings in `lib/models/meeting_models.dart`. Flutter services in `lib/services/` — `educational_pipeline.dart`, `guide_manuscript.dart`, `diagram_generator.dart`, `llm_service.dart`, `meeting_storage_service.dart`, `query_study.dart`.
- Checks and documentation — `tests/test_complete_guide.py`, `tests/test_long_recording.py`, `test/echonote_test.dart`, `README.md`, `IMPLEMENTATION_PROGRESS.md`.

### Checks

- The latest attachment contained instructions only. The local 30-page baseline `build/Day6-final.pdf` and matching saved Day 6 class notes provided the comparison. On-device generation with an isolated analysis cache took 189.8 seconds. After consolidating duplicate tables, the saved analysis was rendered again to `build/Day6-Simplified.pdf`. All 13 chapter titles appear in both the contents and body, with three paragraphs per chapter, 13 figures, three Microsoft Learn screenshots and one code sample. Reviewed all pages via rendered contact sheets. Word opened `build/Day6-Simplified.docx` and exported 13 pages with all titles.
- Dispatch buffer — 10.12 seconds for two chapters on FIFO order and capacity, two diagrams and two pages in `build/Queue-Simplified.pdf`. These timings cover guide generation from existing notes. Both runs used local inference with curated lessons. They do not measure transcription time or wholly original writing.
- Python passed 94 tests. The live speech test skipped because it did not find the required ONNX models. All 31 Flutter tests passed. Dart analysis found no issues. All 55 reference entries passed the structural prose check. It cannot prove factual accuracy.
- The first two unseen camera-aperture runs failed review. The drafts included reversed relationships and unsupported exact measurements. The app withheld incomplete guides. Revisions constrain procedural examples and prevent a disputed mechanism from being treated as an example-only error.
- A third isolated camera run after the retry changes was also withheld. The draft correctly compared the exposure but gave an unreliable optical explanation. The local reviewer also disputed equivalent descriptions of the light ratio. This is an unresolved limitation for unfamiliar subjects. No camera PDF was accepted. The local engine metadata identified Qwen2.5 1.5B writing and Qwen3 4B review under the Bolt preset.
- PyInstaller created a separate preview in `build/simplified-preview/EchoNote/` with preview base 7200. Verified the embedded Python module list and both JSON file hashes. The installed app remained running so a cold start was not tested. No release, tag or installed app changed.

## 12 December 2026 — aperture correction

Added an evidence-selected photography lesson shared by Windows and Flutter, including a comparison of pupil diameter, area, exposure and blur disks. The example uses the f-number ratio and shutter time to check the two-stop change. References include https://cdn.cambridgeincolour.com/tutorials/camera-exposure.htm and https://www.edmundoptics.com/knowledge-center/application-notes/imaging/depth-of-field-and-depth-of-focus . The local model selects the reference from the supplied notes. This addresses a specific failure mode and does not certify unrelated free-form outputs.

Two fresh local runs using independent caches produced one-page PDFs with three paragraphs, a branching diagram, a comparison table and a worked example in 17.91 and 17.66 seconds. The unseen reverse-direction input used stage photography. The dispatch queue check took 10.95 seconds. Checked rendered text and the layout. Flutter analysis was clean and 31 tests passed. Updated the optional live audio test to discover the Windows app model cache and TitaNet Large.
