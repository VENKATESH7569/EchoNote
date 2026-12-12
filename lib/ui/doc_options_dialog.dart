import 'package:material_ui/material_ui.dart';

import '../models/meeting_models.dart';

Future<DocGenOptions?> showDocGenOptionsDialog(
  BuildContext context,
  DocGenOptions initial,
) {
  var opts = initial;
  return showDialog<DocGenOptions>(
    context: context,
    builder: (ctx) => StatefulBuilder(
      builder: (ctx, setState) {
        String hint;
        switch (opts.style) {
          case DocxStylePreset.executiveSummary:
            hint =
                'Executive Summary creates a concise briefing and omits heavy diagrams, code, exercises, and glossary.';
          case DocxStylePreset.actionsAndDecisions:
            hint =
                'Action Items & Decisions emphasizes verified tasks, owners, deadlines, and decisions.';
          case DocxStylePreset.standardSummary:
            hint =
                'Standard Summary covers core topics and examples without appendix heavy sections.';
          case DocxStylePreset.completeLearning:
          case DocxStylePreset.visualGuide:
          case DocxStylePreset.detailedNotes:
          case DocxStylePreset.technicalGuide:
            hint = 'Teach each concept with an original explanation and a visual suited to the topic.';
        }

        final compact = opts.style == DocxStylePreset.executiveSummary ||
            opts.style == DocxStylePreset.actionsAndDecisions;
        final standard = opts.style == DocxStylePreset.standardSummary;
        return AlertDialog(
          title: const Text('Create a learning document'),
          content: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 460),
            child: SingleChildScrollView(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  DropdownButtonFormField<DocxStylePreset>(
                    isExpanded: true,
                    initialValue: opts.style,
                    decoration: const InputDecoration(
                      labelText: 'Document Style',
                      border: OutlineInputBorder(),
                    ),
                    items: DocxStylePreset.values
                        .map(
                          (p) => DropdownMenuItem(
                            value: p,
                            child: Text(
                              p.label,
                              overflow: TextOverflow.ellipsis,
                              maxLines: 1,
                            ),
                          ),
                        )
                        .toList(),
                    onChanged: (v) {
                      if (v != null) {
                        setState(() => opts = opts.copyWith(style: v));
                      }
                    },
                  ),
                  const SizedBox(height: 12),
                  DropdownButtonFormField<ExplanationDepth>(
                    isExpanded: true,
                    initialValue: opts.depth,
                    decoration: const InputDecoration(
                      labelText: 'Learning level',
                      border: OutlineInputBorder(),
                    ),
                    items: ExplanationDepth.values
                        .map(
                          (d) => DropdownMenuItem(
                            value: d,
                            child: Text(
                              d.label,
                              overflow: TextOverflow.ellipsis,
                              maxLines: 1,
                            ),
                          ),
                        )
                        .toList(),
                    onChanged: (v) {
                      if (v != null) {
                        setState(() => opts = opts.copyWith(depth: v));
                      }
                    },
                  ),
                  const SizedBox(height: 8),
                  DropdownButtonFormField<String>(
                    isExpanded: true,
                    initialValue: opts.detail,
                    decoration: const InputDecoration(labelText: 'Explanation depth', border: OutlineInputBorder()),
                    items: [for (final d in ['Concise', 'Standard', 'Comprehensive'])
                      DropdownMenuItem(value: d, child: Text(d))],
                    onChanged: (v) => setState(() => opts = opts.copyWith(detail: v)),
                  ),
                  SwitchListTile(
                    contentPadding: EdgeInsets.zero,
                    title: const Text('Detailed explanations'),
                    value: opts.includeConcepts,
                    onChanged: (v) => setState(() => opts = opts.copyWith(includeConcepts: v)),
                  ),
                  SwitchListTile(
                    contentPadding: EdgeInsets.zero,
                    title: const Text('Before and after tables'),
                    value: opts.includeTables,
                    onChanged: !opts.includeExamples || compact ? null : (v) => setState(() => opts = opts.copyWith(includeTables: v)),
                  ),
                  SwitchListTile(
                    contentPadding: EdgeInsets.zero,
                    title: const Text('Mistakes and fixes'),
                    value: opts.includeMistakes,
                    onChanged: (v) => setState(() => opts = opts.copyWith(includeMistakes: v)),
                  ),
                  SwitchListTile(
                    contentPadding: EdgeInsets.zero,
                    title: const Text('Web images with diagrams'),
                    value: opts.includeScreenshots,
                    onChanged: !opts.includeDiagrams || compact ? null : (v) => setState(() => opts = opts.copyWith(includeScreenshots: v)),
                  ),
                  SwitchListTile(
                    contentPadding: EdgeInsets.zero,
                    title: const Text('Complete guide checks'),
                    value: opts.validateContent,
                    onChanged: opts.style != DocxStylePreset.completeLearning ? null : (v) => setState(() => opts = opts.copyWith(validateContent: v)),
                  ),
                  SwitchListTile(
                    contentPadding: EdgeInsets.zero,
                    title: const Text('Also save editable DOCX'),
                    value: opts.exportDocx,
                    onChanged: (v) => setState(() => opts = opts.copyWith(exportDocx: v)),
                  ),
                  SwitchListTile(
                    contentPadding: EdgeInsets.zero,
                    title: const Text('Include Visual Diagrams'),
                    value: opts.includeDiagrams,
                    onChanged: compact ? null : (v) =>
                        setState(() => opts = opts.copyWith(includeDiagrams: v)),
                  ),
                  SwitchListTile(
                    contentPadding: EdgeInsets.zero,
                    title: const Text('Include Worked Examples'),
                    value: opts.includeExamples,
                    onChanged: compact ? null : (v) =>
                        setState(() => opts = opts.copyWith(includeExamples: v)),
                  ),
                  SwitchListTile(
                    contentPadding: EdgeInsets.zero,
                    title: const Text('Include Code Examples (when relevant)'),
                    value: opts.includeCode,
                    onChanged: compact || standard ? null : (v) =>
                        setState(() => opts = opts.copyWith(includeCode: v)),
                  ),
                  SwitchListTile(
                    contentPadding: EdgeInsets.zero,
                    title: const Text('Include Practice Exercises'),
                    value: opts.includeExercises,
                    onChanged: compact || standard ? null : (v) => setState(
                      () => opts = opts.copyWith(includeExercises: v),
                    ),
                  ),
                  SwitchListTile(
                    contentPadding: EdgeInsets.zero,
                    title: const Text('Include Glossary'),
                    value: opts.includeGlossary,
                    onChanged: compact || standard ? null : (v) =>
                        setState(() => opts = opts.copyWith(includeGlossary: v)),
                  ),
                  SwitchListTile(
                    contentPadding: EdgeInsets.zero,
                    title: const Text('Keep internal source references'),
                    value: opts.includeSourceRefs,
                    onChanged: standard || opts.style == DocxStylePreset.executiveSummary ? null : (v) => setState(
                      () => opts = opts.copyWith(includeSourceRefs: v),
                    ),
                  ),
                  const SizedBox(height: 6),
                  Text(
                    hint,
                    style: Theme.of(ctx).textTheme.bodySmall,
                  ),
                ],
              ),
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.of(ctx).pop(),
              child: const Text('Cancel'),
            ),
            FilledButton.icon(
              onPressed: () => Navigator.of(ctx).pop(opts),
              icon: const Icon(Icons.description_outlined, size: 18),
              label: Text(opts.exportDocx ? 'Generate PDF + Word' : 'Generate PDF'),
            ),
          ],
        );
      },
    ),
  );
}
