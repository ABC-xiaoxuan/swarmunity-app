import 'dart:io';

import 'package:material_ui/material_ui.dart';

import 'pet_sprite_cache.dart';
import 'system_bridge_service.dart';

class CacheStats {
  const CacheStats({
    required this.petSpritesBytes,
    required this.nativeCacheBytes,
    required this.memoryImageBytes,
    required this.memoryImageCount,
  });

  final int petSpritesBytes;
  final int nativeCacheBytes;
  final int memoryImageBytes;
  final int memoryImageCount;

  int get totalDiskBytes => petSpritesBytes + nativeCacheBytes;
  int get totalBytes => totalDiskBytes + memoryImageBytes;

  static String formatBytes(int bytes) {
    if (bytes <= 0) return '0 B';
    if (bytes < 1024) return '$bytes B';
    final kb = bytes / 1024.0;
    if (kb < 1024) return '${kb.toStringAsFixed(1)} KB';
    final mb = kb / 1024.0;
    if (mb < 1024) return '${mb.toStringAsFixed(2)} MB';
    return '${(mb / 1024.0).toStringAsFixed(2)} GB';
  }
}

/// 统计与清理本地磁盘/内存缓存（绝不删除节点配置、密码与未发送草稿）。
class CacheManagerService {
  CacheManagerService._();

  static Future<int> _measureDir(Directory dir) async {
    var total = 0;
    try {
      if (!await dir.exists()) return 0;
      await for (final entity in dir.list(recursive: true, followLinks: false)) {
        if (entity is File) {
          try {
            total += await entity.length();
          } catch (_) {}
        }
      }
    } catch (_) {}
    return total;
  }

  static Future<int> _measurePetSpriteCaches() async {
    var total = 0;
    try {
      final root = Directory.systemTemp;
      if (!await root.exists()) return 0;
      await for (final entity in root.list(followLinks: false)) {
        if (entity is Directory) {
          final name = entity.path.split(Platform.pathSeparator).last;
          if (name.startsWith('swarmunity_pet_sprites_')) {
            total += await _measureDir(entity);
          }
        }
      }
    } catch (_) {}
    return total;
  }

  static Future<int> _clearPetSpriteCaches() async {
    final before = await _measurePetSpriteCaches();
    try {
      final root = Directory.systemTemp;
      if (await root.exists()) {
        await for (final entity in root.list(followLinks: false)) {
          if (entity is Directory) {
            final name = entity.path.split(Platform.pathSeparator).last;
            if (name.startsWith('swarmunity_pet_sprites_')) {
              try {
                await entity.delete(recursive: true);
              } catch (_) {}
            }
          }
        }
      }
    } catch (_) {}
    return before;
  }

  static Future<CacheStats> measure() async {
    final results = await Future.wait<int>([
      _measurePetSpriteCaches(),
      SystemBridgeService.getNativeCacheBytes(),
    ]);
    final imgCache = PaintingBinding.instance.imageCache;
    return CacheStats(
      petSpritesBytes: results[0],
      nativeCacheBytes: results[1],
      memoryImageBytes: imgCache.currentSizeBytes,
      memoryImageCount: imgCache.currentSize,
    );
  }

  static Future<int> clearAll({PetSpriteCache? petSpriteCache}) async {
    final beforeImgBytes = PaintingBinding.instance.imageCache.currentSizeBytes;
    petSpriteCache?.clearMemory();
    PaintingBinding.instance.imageCache.clear();
    PaintingBinding.instance.imageCache.clearLiveImages();

    final freedPet = await _clearPetSpriteCaches();
    final freedNative = await SystemBridgeService.clearNativeCache();
    return freedPet + freedNative + beforeImgBytes;
  }
}
