/// User-selected offline place, independent of phone or photo coordinates.
enum PlaceSource { manual, history }

const maxPlaceNameLength = 100;
const maxPlaceAddressLength = 300;

class NotePlace {
  const NotePlace({
    required this.name,
    this.address = '',
    this.source = PlaceSource.manual,
  });

  final String name;
  final String address;
  final PlaceSource source;

  NotePlace fromHistory() =>
      NotePlace(name: name, address: address, source: PlaceSource.history);

  Map<String, dynamic> toJson() => {
        'name': name,
        'address': address,
        'source': source.name,
      };

  factory NotePlace.fromJson(dynamic json) {
    if (json is! Map<String, dynamic>) {
      throw const FormatException('地点必须是有效对象');
    }
    final name = json['name'], address = json['address'];
    if (name is! String ||
        name.trim().isEmpty ||
        name != name.trim() ||
        name.length > maxPlaceNameLength) {
      throw const FormatException('地点名称不能为空，最多 100 个字符');
    }
    if (address is! String ||
        address != address.trim() ||
        address.length > maxPlaceAddressLength) {
      throw const FormatException('地点地址或说明最多 300 个字符');
    }
    final source = PlaceSource.values.where((s) => s.name == json['source']);
    if (source.length != 1) throw const FormatException('地点来源无效');
    return NotePlace(name: name, address: address, source: source.single);
  }

  bool sameLocation(NotePlace other) =>
      name.toLowerCase() == other.name.toLowerCase() &&
      address.toLowerCase() == other.address.toLowerCase();

  @override
  bool operator ==(Object other) =>
      other is NotePlace &&
      name == other.name &&
      address == other.address &&
      source == other.source;
  @override
  int get hashCode => Object.hash(name, address, source);
}
