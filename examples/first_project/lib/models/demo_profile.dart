/// Profile fields entered with synthetic values in the demo.
final class DemoProfile {
  const DemoProfile({
    required this.name,
    required this.email,
    required this.city,
  });

  static DemoProfile? fromJson(Object? value) {
    if (value
        case {
          'name': final String name,
          'email': final String email,
          'city': final String city,
        }
        when name.isNotEmpty && email.isNotEmpty && city.isNotEmpty) {
      return DemoProfile(name: name, email: email, city: city);
    }
    return null;
  }

  final String name;
  final String email;
  final String city;

  Map<String, Object?> toJson() => {'name': name, 'email': email, 'city': city};
}
