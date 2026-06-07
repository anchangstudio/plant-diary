// ignore_for_file: avoid_print
import 'dart:convert';
import 'dart:io';

void main() async {
  final apiKey = 'AIzaSyBo40C_z0uKaDwDyAh2p5UM88yY2HdCCuM';
  final url = Uri.parse('https://generativelanguage.googleapis.com/v1beta/models?key=$apiKey');
  
  final client = HttpClient();
  try {
    final request = await client.getUrl(url);
    final response = await request.close();
    final body = await response.transform(utf8.decoder).join();
    print('Response Code: ${response.statusCode}');
    print('Body: $body');
  } catch (e) {
    print('Error: \$e');
  } finally {
    client.close();
  }
}
