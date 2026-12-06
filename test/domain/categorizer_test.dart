import 'package:flutter_test/flutter_test.dart';
import 'package:gastos/domain/categorizer.dart';

void main() {
  test('matches known merchants case-insensitively', () {
    expect(suggestCategoryName('COTO CICSA'), 'Supermercado');
    expect(suggestCategoryName('Pago a Rappi Argentina'), 'Comida/Delivery');
    expect(suggestCategoryName('Carga SUBE'), 'Transporte');
    expect(suggestCategoryName('Edenor S.A.'), 'Servicios');
    expect(suggestCategoryName('Farmacity'), 'Salud');
    expect(suggestCategoryName('NETFLIX.COM'), 'Suscripciones');
  });

  test('matches whole words only', () {
    expect(suggestCategoryName('Pablo Pérez'), isNull); // "abl"
    expect(suggestCategoryName('Pepe Argento'), isNull); // "epe"
    expect(suggestCategoryName('Centro de entrenamiento'), isNull); // "tren"
    expect(suggestCategoryName('ABL CABA'), 'Servicios');
    expect(suggestCategoryName("McDonald's"), 'Comida/Delivery');
    expect(suggestCategoryName('Consultorio odontología'), 'Salud');
    expect(suggestCategoryName('Café Martínez'), 'Comida/Delivery');
  });

  test('returns null when nothing matches', () {
    expect(suggestCategoryName('Juan Pérez'), isNull);
    expect(suggestCategoryName(''), isNull);
  });
}
