import 'package:flutter/material.dart';

import '../services/panorama_stitcher.dart';

class ResultPage extends StatelessWidget {
  const ResultPage({required this.result, super.key});

  final PanoramaResult result;

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: const Text(
          'Panorama result',
          style: TextStyle(fontWeight: FontWeight.w800),
        ),
      ),
      body: SafeArea(
        child: ListView(
          padding: const EdgeInsets.fromLTRB(18, 6, 18, 26),
          children: [
            Card(
              clipBehavior: Clip.antiAlias,
              child: InteractiveViewer(
                minScale: 1,
                maxScale: 5,
                child: Image.memory(
                  result.bytes,
                  fit: BoxFit.contain,
                  gaplessPlayback: true,
                ),
              ),
            ),
            const SizedBox(height: 16),
            Text(
              '360° panorama ready',
              style: Theme.of(context).textTheme.headlineSmall,
            ),
            const SizedBox(height: 5),
            Text(
              '${result.width} × ${result.height} px · saved locally as a high-quality JPEG',
            ),
            const SizedBox(height: 14),
            _ReportCard(report: result.report),
            const SizedBox(height: 14),
            Container(
              padding: const EdgeInsets.all(14),
              decoration: BoxDecoration(
                color: const Color(0xFFEAF0FF),
                borderRadius: BorderRadius.circular(15),
              ),
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  const Icon(Icons.folder_rounded, color: Color(0xFF246BFD)),
                  const SizedBox(width: 10),
                  Expanded(
                    child: Text(
                      'Saved to ${result.filePath}',
                      style: const TextStyle(fontWeight: FontWeight.w600),
                    ),
                  ),
                ],
              ),
            ),
            const SizedBox(height: 18),
            FilledButton.icon(
              onPressed: () => Navigator.of(context).pop(),
              icon: const Icon(Icons.camera_alt_rounded),
              label: const Text('Capture another panorama'),
            ),
          ],
        ),
      ),
    );
  }
}

class _ReportCard extends StatelessWidget {
  const _ReportCard({required this.report});

  final StitchQualityReport report;

  @override
  Widget build(BuildContext context) {
    final warnings = report.warnings;
    final safe = warnings.isEmpty;
    return Container(
      padding: const EdgeInsets.fromLTRB(15, 14, 15, 14),
      decoration: BoxDecoration(
        color: safe ? const Color(0xFFEAF8F2) : const Color(0xFFFFF6E4),
        borderRadius: BorderRadius.circular(16),
        border: Border.all(
          color: safe ? const Color(0xFFBFE9D6) : const Color(0xFFF2D89D),
        ),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Icon(
                safe ? Icons.verified_rounded : Icons.info_outline_rounded,
                color: safe ? const Color(0xFF16855B) : const Color(0xFFAD7413),
              ),
              const SizedBox(width: 8),
              Text(
                safe ? 'Capture quality looks good' : 'Capture notes',
                style: const TextStyle(fontWeight: FontWeight.w800),
              ),
            ],
          ),
          const SizedBox(height: 8),
          Text(
            'Frames: ${report.frameCount} · Sensor rotation: ${report.rotationDegrees.toStringAsFixed(0)}° · Max vertical step: ${report.maximumVerticalStepError.toStringAsFixed(1)}°',
          ),
          for (final warning in warnings) ...[
            const SizedBox(height: 5),
            Text('• $warning'),
          ],
        ],
      ),
    );
  }
}
