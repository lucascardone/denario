/// [investment]: broker, CEDEARs, plazo fijo... Its value is updated by
/// hand and its history gives the gain.
enum AccountType { mercadoPago, cash, bank, card, investment }

/// [transfer] mueve plata entre dos billeteras propias: no es gasto ni
/// ingreso y no cuenta en los totales del mes.
enum TxKind { expense, income, transfer }

/// [mago]: added from the month review with MAGO (Mercado Pago's assistant).
enum TxSource { manual, share, notification, email, mago }

enum TxStatus { confirmed, pending }

enum BudgetPeriod { monthly }

/// The two end-of-month talks with Claude: they never mix.
enum ReflectionKind { investments, expenses }
