package br.com.marcelo.apptarefas

import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine

class MainActivity : FlutterActivity() {
    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        // Ponte com o Calendar Provider. Registrada como plugin de verdade para
        // receber o ciclo de vida da Activity, que e do que o pedido de
        // permissao em runtime precisa.
        flutterEngine.plugins.add(CalendarChannel())
    }
}
