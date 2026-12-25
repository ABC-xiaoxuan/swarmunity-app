import 'package:material_ui/material_ui.dart';

import '../core/mobile_theme.dart';
import '../core/swarm_api_client.dart';
import '../models/swarm_models.dart';

/// 1:1 复刻 Web `brand-avatar sm`，优先加载节点 `/api/brand` 的自定义头像，失败回退星环标。
class BrandAvatar extends StatelessWidget {
  const BrandAvatar({
    super.key,
    required this.brand,
    required this.api,
    this.size = 32,
  });

  final BrandInfo brand;
  final SwarmApiClient api;
  final double size;

  @override
  Widget build(BuildContext context) {
    MobileTheme.watch(context);
    final rawAvatar = brand.avatarUrlWithVersion;
    final url = rawAvatar.isNotEmpty ? api.resolveUrl(rawAvatar) : '';

    return Container(
      width: size,
      height: size,
      decoration: BoxDecoration(
        color: MobileTheme.bgCard,
        borderRadius: BorderRadius.circular(size * 0.28),
        border: Border.all(color: MobileTheme.amberBorder, width: 1),
      ),
      clipBehavior: Clip.antiAlias,
      child: url.isNotEmpty && !url.toLowerCase().endsWith('.svg')
          ? Image.network(
              url,
              headers: api.imageAuthHeaders,
              fit: BoxFit.cover,
              cacheWidth: (size * 3).round(),
              errorBuilder: (_, _, _) => _fallback(),
            )
          : _fallback(),
    );
  }

  Widget _fallback() {
    return Container(
      color: MobileTheme.bgElev,
      alignment: Alignment.center,
      child: Icon(
        Icons.hub_rounded,
        color: MobileTheme.amber,
        size: size * 0.56,
      ),
    );
  }
}
