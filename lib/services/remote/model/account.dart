/// Account information model
class Account {
  /// Nickname
  final String name;

  /// Email
  final String email;

  /// Phone number
  final String? mobile;

  /// Avatar path (the raw server value, such as `/image/xxx.png`)
  final String? avatar;

  Account({
    required this.name,
    required this.email,
    this.mobile,
    this.avatar,
  });

  factory Account.fromJson(Map<String, dynamic> json) {
    return Account(
      name: json['name'] as String? ?? json['account'] as String? ?? '',
      email: json['email'] as String? ?? '',
      mobile: json['mobile'] as String?,
      avatar: json['avatar'] as String? ?? json['avatarUrl'] as String?,
    );
  }

  Map<String, dynamic> toJson() => {
        'name': name,
        'email': email,
        if (mobile != null) 'mobile': mobile,
        if (avatar != null) 'avatar': avatar,
      };
}
