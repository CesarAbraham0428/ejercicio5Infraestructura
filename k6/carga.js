// Prueba de carga controlada del frontend (Cliente). Solo lecturas: no escribe en la base de datos.
// Cada iteracion visita paginas del Cliente y consulta proyectos (Cliente -> API -> PostgreSQL),
// asi las trazas en Tempo muestran el recorrido completo.
//
// Uso (solo contra tu propia instancia):
//   k6 run -e BASE_URL=http://<IP>:8080 k6/carga.js
//   docker run --rm -i -e BASE_URL=http://<IP>:8080 grafana/k6 run - < k6/carga.js
import http from 'k6/http';
import { check, group, sleep } from 'k6';

const BASE_URL = __ENV.BASE_URL || 'http://localhost:8080';

export const options = {
  // Escenario: sube a 10 usuarios virtuales, luego a 50, mantiene 2 minutos y baja. ~4 minutos en total.
  stages: [
    { duration: '30s', target: 10 },
    { duration: '1m', target: 50 },
    { duration: '2m', target: 50 },
    { duration: '30s', target: 0 },
  ],
  thresholds: {
    http_req_failed: ['rate<0.01'], // menos de 1 % de errores
    http_req_duration: ['p(95)<800'], // p95 global bajo 800 ms
    'http_req_duration{grupo:api}': ['p(95)<1000'], // p95 de la consulta que llega a la API y la BD
  },
};

export default function () {
  group('paginas', () => {
    for (const ruta of ['/', '/tutorial', '/manual', '/login', '/register', '/inicio']) {
      const res = http.get(`${BASE_URL}${ruta}`, { tags: { grupo: 'paginas' } });
      check(res, { [`GET ${ruta} responde 200`]: (r) => r.status === 200 });
      sleep(0.5);
    }
  });

  group('api', () => {
    const res = http.post(`${BASE_URL}/consultarProyectos`, null, {
      headers: { 'Content-Type': 'application/json' },
      tags: { grupo: 'api' },
    });
    check(res, {
      'POST /consultarProyectos responde 200': (r) => r.status === 200,
      'devuelve una lista JSON': (r) => Array.isArray(r.json()),
    });
  });

  sleep(1);
}
