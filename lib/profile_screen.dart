import 'dart:convert';
import 'package:flutter/material.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:image_picker/image_picker.dart';

class ProfileScreen extends StatefulWidget {
  final String? initialRole; // 'passenger' or 'driver'

  const ProfileScreen({
    super.key,
    this.initialRole,
  });

  @override
  State<ProfileScreen> createState() => _ProfileScreenState();
}

class _ProfileScreenState extends State<ProfileScreen> {
  final _formKey = GlobalKey<FormState>();
  final _picker = ImagePicker();

  // Common User Controllers
  final _nameController = TextEditingController();
  final _phoneController = TextEditingController();
  final _emailController = TextEditingController();

  // Driver Specific Controllers
  final _addressController = TextEditingController();
  final _licenseController = TextEditingController();
  final _cnicController = TextEditingController();
  final _vehicleNumberController = TextEditingController();
  final _vehicleModelController = TextEditingController();
  final _vehicleColorController = TextEditingController();

  String _selectedVehicleType = 'Car';
  final List<String> _vehicleTypes = [
    'Car',
    'Mini',
    'AC Car',
    'Auto',
    'Bike',
    'Delivery Bike'
  ];

  String _currentRole = 'passenger'; // 'passenger' or 'driver'
  bool _isDriverRegistered = false;
  String? _profileImageStr; // Base64 or URL
  bool _isLoading = true;
  bool _isSaving = false;

  @override
  void initState() {
    super.initState();
    _currentRole = (widget.initialRole ?? 'passenger').toLowerCase();
    _loadProfileData();
  }

  @override
  void dispose() {
    _nameController.dispose();
    _phoneController.dispose();
    _emailController.dispose();
    _addressController.dispose();
    _licenseController.dispose();
    _cnicController.dispose();
    _vehicleNumberController.dispose();
    _vehicleModelController.dispose();
    _vehicleColorController.dispose();
    super.dispose();
  }

  Future<void> _loadProfileData() async {
    setState(() => _isLoading = true);
    final user = FirebaseAuth.instance.currentUser;
    if (user == null) {
      if (mounted) setState(() => _isLoading = false);
      return;
    }

    _emailController.text = user.email ?? '';
    _nameController.text = user.displayName ?? '';
    _phoneController.text = user.phoneNumber ?? '';

    try {
      // 1. Fetch User Document
      final userDoc = await FirebaseFirestore.instance
          .collection('users')
          .doc(user.uid)
          .get();

      if (userDoc.exists) {
        final data = userDoc.data() ?? {};
        if (_nameController.text.isEmpty) {
          _nameController.text = data['name']?.toString() ?? '';
        }
        if (_phoneController.text.isEmpty) {
          _phoneController.text = data['phone']?.toString() ?? '';
        }
        _profileImageStr = data['profileImage']?.toString() ??
            data['photoUrl']?.toString() ??
            user.photoURL;

        String? roleFromDb;
        final rawRole = data['role'];
        final rawAccountType = data['accountType'];
        if (rawRole != null) {
          roleFromDb = rawRole.toString().toLowerCase();
        } else if (rawAccountType != null) {
          roleFromDb = rawAccountType.toString().toLowerCase();
        }
        if (widget.initialRole == null && roleFromDb != null) {
          _currentRole = roleFromDb;
        }
        _isDriverRegistered = data['driverRegistrationComplete'] == true ||
            roleFromDb == 'driver';
      }

      // 2. Fetch Driver Document if driver or driver record exists
      final driverDoc = await FirebaseFirestore.instance
          .collection('drivers')
          .doc(user.uid)
          .get();

      if (driverDoc.exists) {
        _isDriverRegistered = true;
        final dData = driverDoc.data() ?? {};
        _addressController.text = dData['address']?.toString() ?? '';
        _licenseController.text = dData['licenseNumber']?.toString() ?? '';
        _cnicController.text = dData['cnicNumber']?.toString() ?? '';
        _vehicleNumberController.text =
            dData['vehicleNumber']?.toString() ?? '';
        _vehicleModelController.text = dData['vehicleModel']?.toString() ?? '';
        _vehicleColorController.text = dData['vehicleColor']?.toString() ?? '';

        final vType = dData['vehicleType']?.toString();
        if (vType != null && vType.isNotEmpty) {
          if (_vehicleTypes.contains(vType)) {
            _selectedVehicleType = vType;
          } else {
            _selectedVehicleType = _vehicleTypes.first;
          }
        }

        if (_profileImageStr == null || _profileImageStr!.isEmpty) {
          _profileImageStr = dData['profileImage']?.toString() ??
              dData['photoUrl']?.toString();
        }
      }
    } catch (e) {
      debugPrint('Error loading profile: $e');
    } finally {
      if (mounted) {
        setState(() => _isLoading = false);
      }
    }
  }

  ImageProvider? _getProfileImageProvider() {
    if (_profileImageStr == null || _profileImageStr!.trim().isEmpty) {
      return null;
    }
    final str = _profileImageStr!.trim();
    if (str.startsWith('http://') || str.startsWith('https://')) {
      return NetworkImage(str);
    }
    try {
      String cleanBase64 = str;
      if (str.contains(',')) {
        cleanBase64 = str.split(',').last;
      }
      final bytes = base64Decode(cleanBase64.replaceAll(RegExp(r'\s+'), ''));
      return MemoryImage(bytes);
    } catch (e) {
      debugPrint('Base64 decode error: $e');
      return null;
    }
  }

  void _showImagePickerBottomSheet() {
    showModalBottomSheet(
      context: context,
      backgroundColor: const Color(0xFF0A181D),
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(24)),
      ),
      builder: (ctx) => SafeArea(
        child: Padding(
          padding: const EdgeInsets.symmetric(vertical: 16, horizontal: 20),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Center(
                child: Container(
                  width: 40,
                  height: 4,
                  decoration: BoxDecoration(
                    color: Colors.white24,
                    borderRadius: BorderRadius.circular(10),
                  ),
                ),
              ),
              const SizedBox(height: 16),
              const Text(
                'Profile Picture',
                style: TextStyle(
                  color: Colors.white,
                  fontSize: 18,
                  fontWeight: FontWeight.bold,
                ),
              ),
              const SizedBox(height: 16),
              ListTile(
                leading: Container(
                  padding: const EdgeInsets.all(10),
                  decoration: BoxDecoration(
                    color: const Color(0xFF102A25),
                    borderRadius: BorderRadius.circular(12),
                  ),
                  child: const Icon(Icons.photo_camera_rounded,
                      color: Color(0xFFB7FF18)),
                ),
                title: const Text('Take Photo',
                    style: TextStyle(
                        color: Colors.white, fontWeight: FontWeight.w600)),
                subtitle: const Text('Use camera to take a picture',
                    style: TextStyle(color: Colors.white54, fontSize: 12)),
                onTap: () {
                  Navigator.pop(ctx);
                  _pickImage(ImageSource.camera);
                },
              ),
              ListTile(
                leading: Container(
                  padding: const EdgeInsets.all(10),
                  decoration: BoxDecoration(
                    color: const Color(0xFF102A25),
                    borderRadius: BorderRadius.circular(12),
                  ),
                  child: const Icon(Icons.photo_library_rounded,
                      color: Color(0xFFB7FF18)),
                ),
                title: const Text('Choose from Gallery',
                    style: TextStyle(
                        color: Colors.white, fontWeight: FontWeight.w600)),
                subtitle: const Text('Select an image from gallery',
                    style: TextStyle(color: Colors.white54, fontSize: 12)),
                onTap: () {
                  Navigator.pop(ctx);
                  _pickImage(ImageSource.gallery);
                },
              ),
              if (_profileImageStr != null && _profileImageStr!.isNotEmpty)
                ListTile(
                  leading: Container(
                    padding: const EdgeInsets.all(10),
                    decoration: BoxDecoration(
                      color: Colors.redAccent.withOpacity(0.15),
                      borderRadius: BorderRadius.circular(12),
                    ),
                    child: const Icon(Icons.delete_outline_rounded,
                        color: Colors.redAccent),
                  ),
                  title: const Text('Remove Photo',
                      style: TextStyle(
                          color: Colors.redAccent,
                          fontWeight: FontWeight.w600)),
                  onTap: () {
                    Navigator.pop(ctx);
                    setState(() {
                      _profileImageStr = null;
                    });
                  },
                ),
            ],
          ),
        ),
      ),
    );
  }

  Future<void> _pickImage(ImageSource source) async {
    try {
      final pickedFile = await _picker.pickImage(
        source: source,
        maxWidth: 500,
        maxHeight: 500,
        imageQuality: 70,
      );

      if (pickedFile == null) return;

      final bytes = await pickedFile.readAsBytes();
      final base64Str = base64Encode(bytes);
      final formattedBase64 = 'data:image/jpeg;base64,$base64Str';

      if (!mounted) return;

      setState(() {
        _profileImageStr = formattedBase64;
      });

      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('Profile picture selected. Tap "Save Changes" to update.'),
          duration: Duration(seconds: 2),
        ),
      );
    } catch (e) {
      debugPrint('Error picking image: $e');
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Failed to select image: $e')),
        );
      }
    }
  }

  Future<void> _saveProfile() async {
    if (!_formKey.currentState!.validate()) return;
    final user = FirebaseAuth.instance.currentUser;
    if (user == null) return;

    setState(() => _isSaving = true);

    try {
      final name = _nameController.text.trim();
      final phone = _phoneController.text.trim();

      // 1. Update FirebaseAuth Display Name
      await user.updateDisplayName(name);

      final isDriver = _currentRole == 'driver';

      // 2. Base payload for users collection
      final userUpdateData = <String, dynamic>{
        'uid': user.uid,
        'name': name,
        'phone': phone,
        'email': user.email ?? _emailController.text.trim(),
        'role': _currentRole,
        'updatedAt': FieldValue.serverTimestamp(),
      };

      if (_profileImageStr != null) {
        userUpdateData['profileImage'] = _profileImageStr;
        userUpdateData['photoUrl'] = _profileImageStr;
      } else {
        userUpdateData['profileImage'] = FieldValue.delete();
        userUpdateData['photoUrl'] = FieldValue.delete();
      }

      await FirebaseFirestore.instance
          .collection('users')
          .doc(user.uid)
          .set(userUpdateData, SetOptions(merge: true));

      // 3. Update drivers collection if Driver mode
      if (isDriver || _isDriverRegistered) {
        final driverUpdateData = <String, dynamic>{
          'uid': user.uid,
          'name': name,
          'phone': phone,
          'email': user.email ?? '',
          'address': _addressController.text.trim(),
          'licenseNumber': _licenseController.text.trim(),
          'cnicNumber': _cnicController.text.trim(),
          'vehicleType': _selectedVehicleType,
          'vehicleNumber': _vehicleNumberController.text.trim(),
          'vehicleModel': _vehicleModelController.text.trim(),
          'vehicleColor': _vehicleColorController.text.trim(),
          'updatedAt': FieldValue.serverTimestamp(),
        };

        if (_profileImageStr != null) {
          driverUpdateData['profileImage'] = _profileImageStr;
          driverUpdateData['photoUrl'] = _profileImageStr;
        } else {
          driverUpdateData['profileImage'] = FieldValue.delete();
          driverUpdateData['photoUrl'] = FieldValue.delete();
        }

        await FirebaseFirestore.instance
            .collection('drivers')
            .doc(user.uid)
            .set(driverUpdateData, SetOptions(merge: true));
      }

      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text('Profile updated successfully!'),
            backgroundColor: Color(0xFF0C3D2B),
          ),
        );
      }
    } catch (e) {
      debugPrint('Error saving profile: $e');
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text('Failed to update profile: $e'),
            backgroundColor: Colors.redAccent,
          ),
        );
      }
    } finally {
      if (mounted) {
        setState(() => _isSaving = false);
      }
    }
  }

  Widget _buildField({
    required TextEditingController controller,
    required String label,
    required IconData icon,
    TextInputType type = TextInputType.text,
    bool readOnly = false,
    int maxLines = 1,
    String? Function(String?)? validator,
  }) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 14),
      child: TextFormField(
        controller: controller,
        keyboardType: type,
        readOnly: readOnly,
        maxLines: maxLines,
        style: TextStyle(
          color: readOnly ? Colors.white60 : Colors.white,
          fontWeight: FontWeight.w600,
        ),
        validator: validator ??
            (readOnly
                ? null
                : (val) => val == null || val.trim().isEmpty
                    ? '$label is required'
                    : null),
        decoration: InputDecoration(
          labelText: label,
          labelStyle: const TextStyle(color: Colors.white60, fontSize: 14),
          prefixIcon: Icon(icon, color: const Color(0xFFB7FF18), size: 22),
          suffixIcon: readOnly
              ? const Icon(Icons.lock_outline_rounded,
                  color: Colors.white30, size: 18)
              : null,
          filled: true,
          fillColor: readOnly ? const Color(0xFF071217) : const Color(0xFF0A181D),
          enabledBorder: OutlineInputBorder(
            borderRadius: BorderRadius.circular(16),
            borderSide: const BorderSide(color: Colors.white12),
          ),
          focusedBorder: OutlineInputBorder(
            borderRadius: BorderRadius.circular(16),
            borderSide: const BorderSide(color: Color(0xFFB7FF18), width: 1.5),
          ),
          errorBorder: OutlineInputBorder(
            borderRadius: BorderRadius.circular(16),
            borderSide: const BorderSide(color: Colors.redAccent),
          ),
          focusedErrorBorder: OutlineInputBorder(
            borderRadius: BorderRadius.circular(16),
            borderSide: const BorderSide(color: Colors.redAccent, width: 1.5),
          ),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final imageProvider = _getProfileImageProvider();
    final isDriver = _currentRole == 'driver';

    return Scaffold(
      backgroundColor: const Color(0xFF061116),
      appBar: AppBar(
        backgroundColor: Colors.transparent,
        foregroundColor: Colors.white,
        elevation: 0,
        centerTitle: true,
        title: const Text(
          'My Profile',
          style: TextStyle(fontWeight: FontWeight.w900, fontSize: 20),
        ),
        actions: [
          IconButton(
            onPressed: _isSaving ? null : _saveProfile,
            icon: _isSaving
                ? const SizedBox(
                    width: 20,
                    height: 20,
                    child: CircularProgressIndicator(
                        color: Color(0xFFB7FF18), strokeWidth: 2),
                  )
                : const Icon(Icons.check_circle_rounded,
                    color: Color(0xFFB7FF18), size: 28),
            tooltip: 'Save Profile',
          ),
        ],
      ),
      body: _isLoading
          ? const Center(
              child: CircularProgressIndicator(color: Color(0xFFB7FF18)),
            )
          : SafeArea(
              child: Form(
                key: _formKey,
                child: ListView(
                  padding: const EdgeInsets.fromLTRB(18, 8, 18, 30),
                  children: [
                    // ==========================================
                    // PROFILE HEADER & AVATAR CARD
                    // ==========================================
                    Container(
                      padding: const EdgeInsets.symmetric(
                          vertical: 24, horizontal: 16),
                      decoration: BoxDecoration(
                        gradient: const LinearGradient(
                          colors: [Color(0xFF0C3D2B), Color(0xFF071B20)],
                          begin: Alignment.topLeft,
                          end: Alignment.bottomRight,
                        ),
                        borderRadius: BorderRadius.circular(24),
                        border: Border.all(color: const Color(0x669CFF16)),
                      ),
                      child: Column(
                        children: [
                          // Avatar Stack with Edit Badge
                          GestureDetector(
                            onTap: _showImagePickerBottomSheet,
                            child: Stack(
                              children: [
                                Container(
                                  padding: const EdgeInsets.all(4),
                                  decoration: BoxDecoration(
                                    shape: BoxShape.circle,
                                    border: Border.all(
                                      color: const Color(0xFFB7FF18),
                                      width: 2.5,
                                    ),
                                  ),
                                  child: CircleAvatar(
                                    radius: 46,
                                    backgroundColor: const Color(0xFF0A181D),
                                    backgroundImage: imageProvider,
                                    child: imageProvider == null
                                        ? Text(
                                            _nameController.text.isNotEmpty
                                                ? _nameController.text[0]
                                                    .toUpperCase()
                                                : 'U',
                                            style: const TextStyle(
                                              color: Color(0xFFB7FF18),
                                              fontSize: 38,
                                              fontWeight: FontWeight.bold,
                                            ),
                                          )
                                        : null,
                                  ),
                                ),
                                Positioned(
                                  bottom: 2,
                                  right: 2,
                                  child: Container(
                                    padding: const EdgeInsets.all(7),
                                    decoration: const BoxDecoration(
                                      color: Color(0xFFB7FF18),
                                      shape: BoxShape.circle,
                                      boxShadow: [
                                        BoxShadow(
                                          color: Colors.black45,
                                          blurRadius: 6,
                                        )
                                      ],
                                    ),
                                    child: const Icon(
                                      Icons.camera_alt_rounded,
                                      color: Colors.black,
                                      size: 18,
                                    ),
                                  ),
                                ),
                              ],
                            ),
                          ),
                          const SizedBox(height: 12),
                          Text(
                            _nameController.text.isNotEmpty
                                ? _nameController.text
                                : 'User Profile',
                            style: const TextStyle(
                              color: Colors.white,
                              fontSize: 22,
                              fontWeight: FontWeight.w900,
                            ),
                          ),
                          const SizedBox(height: 4),
                          Text(
                            _emailController.text,
                            style: const TextStyle(
                              color: Colors.white60,
                              fontSize: 14,
                            ),
                          ),
                          const SizedBox(height: 14),

                          // Role Selector Chip / Toggle
                          Row(
                            mainAxisAlignment: MainAxisAlignment.center,
                            children: [
                              _roleChip(
                                label: 'Passenger',
                                icon: Icons.person_rounded,
                                isSelected: _currentRole == 'passenger',
                                onTap: () {
                                  setState(() => _currentRole = 'passenger');
                                },
                              ),
                              const SizedBox(width: 10),
                              _roleChip(
                                label: 'Driver',
                                icon: Icons.directions_car_rounded,
                                isSelected: _currentRole == 'driver',
                                onTap: () {
                                  setState(() => _currentRole = 'driver');
                                },
                              ),
                            ],
                          ),
                        ],
                      ),
                    ),

                    const SizedBox(height: 24),

                    // ==========================================
                    // PERSONAL INFORMATION SECTION
                    // ==========================================
                    const Text(
                      'PERSONAL INFORMATION',
                      style: TextStyle(
                        color: Color(0xFFB7FF18),
                        fontSize: 13,
                        fontWeight: FontWeight.w900,
                        letterSpacing: 1.2,
                      ),
                    ),
                    const SizedBox(height: 12),

                    _buildField(
                      controller: _nameController,
                      label: 'Full Name',
                      icon: Icons.person_outline_rounded,
                    ),

                    _buildField(
                      controller: _phoneController,
                      label: 'Phone Number',
                      icon: Icons.phone_outlined,
                      type: TextInputType.phone,
                    ),

                    _buildField(
                      controller: _emailController,
                      label: 'Email Address',
                      icon: Icons.email_outlined,
                      readOnly: true,
                    ),

                    // ==========================================
                    // DRIVER INFORMATION SECTION (IF DRIVER MODE)
                    // ==========================================
                    if (isDriver) ...[
                      const SizedBox(height: 16),
                      const Text(
                        'DRIVER & VEHICLE INFORMATION',
                        style: TextStyle(
                          color: Color(0xFFB7FF18),
                          fontSize: 13,
                          fontWeight: FontWeight.w900,
                          letterSpacing: 1.2,
                        ),
                      ),
                      const SizedBox(height: 12),

                      _buildField(
                        controller: _addressController,
                        label: 'Residential Address',
                        icon: Icons.location_on_outlined,
                        maxLines: 2,
                      ),

                      _buildField(
                        controller: _cnicController,
                        label: 'CNIC Number',
                        icon: Icons.badge_outlined,
                        type: TextInputType.number,
                      ),

                      _buildField(
                        controller: _licenseController,
                        label: 'Driving License Number',
                        icon: Icons.credit_card_outlined,
                      ),

                      // Vehicle Type Dropdown
                      Padding(
                        padding: const EdgeInsets.only(bottom: 14),
                        child: DropdownButtonFormField<String>(
                          value: _selectedVehicleType,
                          dropdownColor: const Color(0xFF0A181D),
                          style: const TextStyle(
                              color: Colors.white, fontWeight: FontWeight.w600),
                          decoration: InputDecoration(
                            labelText: 'Vehicle Category',
                            labelStyle: const TextStyle(
                                color: Colors.white60, fontSize: 14),
                            prefixIcon: const Icon(
                                Icons.directions_car_filled_outlined,
                                color: Color(0xFFB7FF18),
                                size: 22),
                            filled: true,
                            fillColor: const Color(0xFF0A181D),
                            enabledBorder: OutlineInputBorder(
                              borderRadius: BorderRadius.circular(16),
                              borderSide: const BorderSide(color: Colors.white12),
                            ),
                            focusedBorder: OutlineInputBorder(
                              borderRadius: BorderRadius.circular(16),
                              borderSide: const BorderSide(
                                  color: Color(0xFFB7FF18), width: 1.5),
                            ),
                          ),
                          items: _vehicleTypes.map((v) {
                            return DropdownMenuItem<String>(
                              value: v,
                              child: Text(v),
                            );
                          }).toList(),
                          onChanged: (val) {
                            if (val != null) {
                              setState(() => _selectedVehicleType = val);
                            }
                          },
                        ),
                      ),

                      _buildField(
                        controller: _vehicleNumberController,
                        label: 'Vehicle Number Plate',
                        icon: Icons.confirmation_number_outlined,
                      ),

                      _buildField(
                        controller: _vehicleModelController,
                        label: 'Vehicle Model & Year',
                        icon: Icons.car_repair_outlined,
                      ),

                      _buildField(
                        controller: _vehicleColorController,
                        label: 'Vehicle Color',
                        icon: Icons.palette_outlined,
                      ),
                    ],

                    const SizedBox(height: 18),

                    // ==========================================
                    // SAVE BUTTON
                    // ==========================================
                    SizedBox(
                      height: 56,
                      child: ElevatedButton(
                        onPressed: _isSaving ? null : _saveProfile,
                        style: ElevatedButton.styleFrom(
                          backgroundColor: const Color(0xFFB7FF18),
                          foregroundColor: Colors.black,
                          disabledBackgroundColor: Colors.white12,
                          elevation: 2,
                          shape: RoundedRectangleBorder(
                            borderRadius: BorderRadius.circular(18),
                          ),
                        ),
                        child: _isSaving
                            ? const Row(
                                mainAxisAlignment: MainAxisAlignment.center,
                                children: [
                                  SizedBox(
                                    width: 20,
                                    height: 20,
                                    child: CircularProgressIndicator(
                                      color: Colors.black,
                                      strokeWidth: 2.5,
                                    ),
                                  ),
                                  SizedBox(width: 12),
                                  Text(
                                    'Saving Changes...',
                                    style: TextStyle(
                                      fontWeight: FontWeight.w900,
                                      fontSize: 16,
                                    ),
                                  ),
                                ],
                              )
                            : const Text(
                                'Save Profile Changes',
                                style: TextStyle(
                                  fontWeight: FontWeight.w900,
                                  fontSize: 16,
                                ),
                              ),
                      ),
                    ),
                  ],
                ),
              ),
            ),
    );
  }

  Widget _roleChip({
    required String label,
    required IconData icon,
    required bool isSelected,
    required VoidCallback onTap,
  }) {
    return GestureDetector(
      onTap: onTap,
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 200),
        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
        decoration: BoxDecoration(
          color: isSelected
              ? const Color(0xFFB7FF18)
              : Colors.white.withOpacity(0.08),
          borderRadius: BorderRadius.circular(20),
          border: Border.all(
            color: isSelected ? const Color(0xFFB7FF18) : Colors.white24,
          ),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(
              icon,
              size: 18,
              color: isSelected ? Colors.black : Colors.white70,
            ),
            const SizedBox(width: 6),
            Text(
              label,
              style: TextStyle(
                color: isSelected ? Colors.black : Colors.white70,
                fontWeight: isSelected ? FontWeight.w900 : FontWeight.w600,
                fontSize: 13,
              ),
            ),
          ],
        ),
      ),
    );
  }
}
