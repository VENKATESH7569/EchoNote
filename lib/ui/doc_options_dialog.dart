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
          case DocxStylePreset.visualGuide:
          case DocxStylePreset.detailedNotes:
          case DocxStylePreset.technicalGuide:
            hint = 'Full learning guide honoring all toggle switches below.';
        }

        return AlertDialog(
          title: const Text('Customize explaination.docx'),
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
                      labelText: 'Explanation Depth',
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
                  SwitchListTile(
                    contentPadding: EdgeInsets.zero,
                    title: const Text('Include Visual Diagrams'),
                    value: opts.includeDiagrams,
                    onChanged: (v) =>
                        setState(() => opts = opts.copyWith(includeDiagrams: v)),
                  ),
                  SwitchListTile(
                    contentPadding: EdgeInsets.zero,
                    title: const Text('Include Worked Examples'),
                    value: opts.includeExamples,
                    onChanged: (v) =>
                        setState(() => opts = opts.copyWith(includeExamples: v)),
                  ),
                  SwitchListTile(
                    contentPadding: EdgeInsets.zero,
                    title: const Text('Include Code Examples (when relevant)'),
                    value: opts.includeCode,
                    onChanged: (v) =>
                        setState(() => opts = opts.copyWith(includeCode: v)),
                  ),
                  SwitchListTile(
                    contentPadding: EdgeInsets.zero,
                    title: const Text('Include Practice Exercises'),
                    value: opts.includeExercises,
                    onChanged: (v) => setState(
                      () => opts = opts.copyWith(includeExercises: v),
                    ),
                  ),
                  SwitchListTile(
                    contentPadding: EdgeInsets.zero,
                    title: const Text('Include Glossary'),
                    value: opts.includeGlossary,
                    onChanged: (v) =>
                        setState(() => opts = opts.copyWith(includeGlossary: v)),
                  ),
                  SwitchListTile(
                    contentPadding: EdgeInsets.zero,
                    title: const Text('Include Source References'),
                    value: opts.includeSourceRefs,
                    onChanged: (v) => setState(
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
              label: const Text('Generate DOCX'),
            ),
          ],
        );
      },
    ),
  );
}
