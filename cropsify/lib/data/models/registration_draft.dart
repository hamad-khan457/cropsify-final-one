/// The details a sign-up was submitted with, kept so the address can be
/// corrected without retyping everything.
///
/// Changing the email means re-submitting the whole registration — the backend
/// keys a pending sign-up on its email — so every field has to travel with it.
class RegistrationDraft {
  final String fullName;
  final String email;
  final String phone;
  final String cnic;
  final String password;
  final String role;

  const RegistrationDraft({
    required this.fullName,
    required this.email,
    required this.phone,
    required this.cnic,
    required this.password,
    required this.role,
  });

  RegistrationDraft withEmail(String newEmail) => RegistrationDraft(
        fullName: fullName,
        email: newEmail,
        phone: phone,
        cnic: cnic,
        password: password,
        role: role,
      );
}
