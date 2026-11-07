import 'package:hive_ce/hive.dart';

enum AuthType { password, privateKey }

class AuthTypeAdapter extends TypeAdapter<AuthType> {
  @override
  final int typeId = 2;
  @override
  AuthType read(BinaryReader reader) => AuthType.values[reader.readByte()];
  @override
  void write(BinaryWriter writer, AuthType obj) => writer.writeByte(obj.index);
}

@HiveType(typeId: 1)
class ServerProfile extends HiveObject {
  @HiveField(0)
  final String id;

  @HiveField(1)
  String name;

  @HiveField(2)
  String host;

  @HiveField(3)
  int port;

  @HiveField(4)
  String username;

  @HiveField(5)
  AuthType authType;

  ServerProfile({
    required this.id,
    required this.name,
    required this.host,
    required this.port,
    required this.username,
    required this.authType,
  });
}

class ServerProfileAdapter extends TypeAdapter<ServerProfile> {
  @override
  final int typeId = 1;
  @override
  ServerProfile read(BinaryReader reader) {
    final numOfFields = reader.readByte();
    final fields = <int, dynamic>{};
    for (var i = 0; i < numOfFields; i++) {
      final key = reader.readByte();
      final value = reader.read();
      fields[key] = value;
    }
    return ServerProfile(
      id: fields[0] as String,
      name: fields[1] as String,
      host: fields[2] as String,
      port: fields[3] as int,
      username: fields[4] as String,
      authType: fields[5] as AuthType,
    );
  }
  @override
  void write(BinaryWriter writer, ServerProfile obj) {
    writer
      ..writeByte(6)
      ..writeByte(0)..write(obj.id)
      ..writeByte(1)..write(obj.name)
      ..writeByte(2)..write(obj.host)
      ..writeByte(3)..write(obj.port)
      ..writeByte(4)..write(obj.username)
      ..writeByte(5)..write(obj.authType);
  }
}
