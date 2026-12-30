import 'dart:typed_data';
import 'package:flutter/material.dart';
import 'mobile_wafer.dart';

class SampleCover extends StatelessWidget {
  const SampleCover({super.key, required this.image, required this.position});
  final Uint8List? image;
  final int position;

  @override
  Widget build(BuildContext context) {
    const colors = [
      [Color(0xff064a46), Color(0xff159b83)],
      [Color(0xff263963), Color(0xff6879bd)],
      [Color(0xff10415c), Color(0xff3b97a3)],
      [Color(0xff483368), Color(0xff936cb5)],
    ];
    final placeholder = DecoratedBox(
      decoration: BoxDecoration(
        gradient: LinearGradient(colors: colors[position % colors.length]),
      ),
      child: const Center(child: FittedBox(child: WaferArt())),
    );
    return image == null
        ? placeholder
        : Image.memory(
            image!,
            fit: BoxFit.cover,
            errorBuilder: (_, _, _) => placeholder,
          );
  }
}
