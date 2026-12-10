"use strict";
/**
 * Rutas /api/asistente/* de un sistema. Lo propio de cada sistema llega por el adaptador:
 *
 *   asistente.montar(app, {
 *     auth, qRow, qRows, qRun, uuidv4,
 *     sistema: "Skuld", puerto,
 *     herramientas: [...],                       // definiciones del catálogo (ver catalogo.js)
 *     bloqueSistema: "texto del prompt propio",
 *     puedeEscribir(usuario) -> bool,
 *     clienteDelContexto(req, clientIdPedido) -> clientId | null (o promesa)   // valida el acceso, nunca confía en el pedido
 *     usuarioDe(req) -> { id, username, role, nombre? }   // de la sesión; el modelo lo ve en el contexto
 *     config?: () => cfg                         // por defecto, del entorno (proveedores.configDesdeEntorno)
 *     escrituras?: "proponer" (por defecto: las escrituras esperan la aprobación de la persona) | "deshabilitadas",
 *     esAdmin?(usuario) -> bool                  // por defecto role === "admin"
 *     nombre?: async () => string | null         // nombre elegido por el admin (si no, ASISTENTE_NOMBRE o "Forseti")
 *     puedeUsar?(usuario) -> bool             // si su perfil lo habilita (por defecto, todos; después ASISTENTE_USUARIOS)
 *     prefijo?: "/api"                       // dónde vive la API (Heimdall: /heimdall/api); las rutas del asistente van ahí
 *     cabeceraCliente?: "X-Client-Context"    // cabecera de la organización elegida por el staff (Gjallarhorn: X-Org-Context)
 *     // Instalación compartida (SaaS): configuración por organización (ver organizaciones.js). Los tres juntos.
 *     organizacionDe?(usuario) -> orgId | null   // la organización PROPIA del usuario (nunca la que eligió en pantalla);
 *                                                // null = personal de la instalación, que usa el .env
 *     listarOrganizaciones?() -> [{ id, nombre }]
 *     esStaffAdmin?(usuario) -> bool             // quién configura la IA de cada organización
 *     auditar?(req, accion, detalle)             // al registro propio del sistema
 *     soloLocal?: bool                           // ediciones Community: solo IA local. No monta la pantalla de
 *                                                // configuración (nada de proveedores pagos ni multi-clave) y
 *                                                // rechaza cualquier proveedor que mande los datos afuera (externo).
 *   });
 *
 * Rutas:
 *   GET  /api/asistente/estado                 si está configurado, proveedor, modelo, si los datos salen
 *   GET  /api/asistente/modelos                (admin) modelos que ofrece el proveedor configurado
 *   POST /api/asistente/probar                 (admin) pedido mínimo sin datos: conexión, modelo y demora
 *   POST /api/asistente/sesiones               { contexto } -> { id }
 *   GET  /api/asistente/sesiones               las propias
 *   GET  /api/asistente/sesiones/:id           mensajes visibles y acciones
 *   POST /api/asistente/sesiones/:id/mensajes  { texto, contexto? } -> respuesta en vivo (SSE)
 *   POST /api/asistente/sesiones/:id/aprobar   { decision, llamadas? } -> ejecuta lo aprobado y sigue (SSE)
 *   POST /api/asistente/sesiones/:id/cortar
 *   GET  /api/asistente/instalacion                    (personal admin) configuración de la instalación: la guardada y la del .env
 *   PUT  /api/asistente/instalacion                    (personal admin) { proveedor, modelo, clave?, esfuerzo, usuarios, activo }
 *   DELETE /api/asistente/instalacion                  (personal admin) vuelve a la del .env
 *   GET  /api/asistente/instalacion/modelos            (personal admin)
 *   POST /api/asistente/instalacion/probar             (personal admin) pedido mínimo sin datos
 *   GET  /api/asistente/organizaciones                 (personal admin) organizaciones, su configuración y consumo del mes
 *   PUT  /api/asistente/organizaciones/:org            (personal admin) { proveedor, modelo, clave?, esfuerzo, usuarios, activo }
 *   DELETE /api/asistente/organizaciones/:org          (personal admin)
 *   GET  /api/asistente/organizaciones/:org/modelos    (personal admin)
 *   POST /api/asistente/organizaciones/:org/probar     (personal admin) pedido mínimo sin datos con la clave de la organización
 */

const proveedores = require("./proveedores");
const { crearCatalogo } = require("./catalogo");
const { crearEjecutor } = require("./ejecutor");
const { ejecutarTurno } = require("./ciclo");
const { crearRegistro, prepararEsquema } = require("./auditoria");
const { armarSystem, bloqueContexto } = require("./prompt");
const { crearConfigOrg, PROVEEDORES_ORG, ORG_INSTALACION } = require("./organizaciones");

const MAX_TEXTO = 8000;

/** Solo campos conocidos del contexto de pantalla, acotados. El clientId lo valida el adaptador. */
function limpiarContexto(c) {
  if (!c || typeof c !== "object") return {};
  const s = (v, n) => (typeof v === "string" ? v.slice(0, n) : undefined);
  let seleccion;
  if (c.seleccion !== undefined) {
    const t = typeof c.seleccion === "string" ? c.seleccion : JSON.stringify(c.seleccion);
    seleccion = String(t).slice(0, 1500);
  }
  return { ruta: s(c.ruta, 200), clientId: s(c.clientId, 64), clienteNombre: s(c.clienteNombre, 200),
           pestana: s(c.pestana, 100), elemento: s(c.elemento, 200), seleccion };
}

/**
 * Qué decirle a la persona cuando el proveedor falla. Sin crédito, clave inválida o límite de pedidos no son errores
 * del asistente: con el mensaje genérico parecía que algo se había roto (Heimdall, 07/12, la cuenta se quedó sin
 * crédito). El detalle técnico queda en el registro del servidor, no en la pantalla.
 */
function mensajeDeError(e) {
  const t = String(e?.message || "");
  if (/credit balance|insufficient_quota|billing|quota/i.test(t)) return "El proveedor de IA rechazó el pedido por falta de crédito en la cuenta. Avisale al administrador del sistema.";
  if (e?.status === 401 || e?.status === 403 || /api key|authentication|invalid x-api-key/i.test(t)) return "El proveedor de IA rechazó la clave configurada. Avisale al administrador del sistema.";
  if (e?.status === 429 || /rate limit/i.test(t)) return "El proveedor de IA está limitando los pedidos. Probá de nuevo en unos minutos.";
  if (e?.status === 529 || /overloaded/i.test(t)) return "El proveedor de IA está saturado. Probá de nuevo en unos minutos.";
  return "El asistente no pudo completar el pedido";
}

/** Cómo se presenta a la persona en el contexto: usuario, nombre y rol, de la sesión. */
const quienEs = (u) => `${u.username}${u.nombre ? ` (${u.nombre})` : ""}, rol ${u.role}`;

function montar(app, deps) {
  const faltan = ["auth", "qRow", "qRows", "qRun", "uuidv4", "sistema", "puerto", "herramientas", "puedeEscribir", "clienteDelContexto", "usuarioDe"]
    .filter((k) => deps[k] === undefined);
  if (faltan.length) throw new Error(`asistente.montar: faltan dependencias: ${faltan.join(", ")}`);
  const { auth, sistema, puedeEscribir, clienteDelContexto, usuarioDe } = deps;

  const P = deps.prefijo || "/api";   // dónde vive la API del sistema (Heimdall: /heimdall/api)
  const catalogo = crearCatalogo(deps.herramientas, { prefijo: P });
  const ejecutor = crearEjecutor({ puerto: deps.puerto, cabeceraCliente: deps.cabeceraCliente, prefijo: P });
  const registro = crearRegistro(deps);
  // El nombre lo puede cambiar el admin: el prompt se arma por pedido (si no cambia, el texto es el mismo y la
  // caché del proveedor se sigue aprovechando).
  async function nombreDe(cfg) {
    const elegido = deps.nombre ? await deps.nombre().catch(() => null) : null;
    return String(elegido || cfg?.nombre || "Forseti").trim().slice(0, 40);
  }
  const leerConfig = deps.config || (() => proveedores.configDesdeEntorno());
  const enCurso = new Map();   // sesionId -> AbortController
  const cfgOrg = crearConfigOrg(deps);
  const porOrganizacion = typeof deps.organizacionDe === "function";

  const instancias = new Map();   // config (con la clave) -> proveedor creado; solo en memoria
  function instanciar(cfg) {
    const k = JSON.stringify(cfg);
    let e = instancias.get(k);
    if (!e) {
      if (instancias.size > 100) instancias.clear();
      e = { p: proveedores.crear(cfg), cfg };
      // Edición Community (solo IA local): si el proveedor configurado manda los datos afuera, no se usa.
      if (deps.soloLocal && e.p.externo) {
        const err = new Error("Esta edición Community solo admite IA local (Ollama o un servidor compatible en tu red): así los datos no salen del equipo. Revisá ASISTENTE_PROVEEDOR en el .env.");
        err.soloLocal = true;
        throw err;
      }
      instancias.set(k, e);
    }
    return e;
  }

  /**
   * El proveedor de quien pide. 🔑 Un usuario de una organización usa SOLO la configuración de su organización (su
   * clave): si no tiene, no hay asistente, nunca la de la instalación. El personal (sin organización) usa el .env.
   * La organización es la PROPIA del usuario, no la que eligió en pantalla: el personal que trabaja sobre un cliente
   * sigue usando la configuración de la instalación.
   *
   * La de la instalación: la cargada desde la pantalla (cifrada en la base) manda; si no hay, la del .env. Si la de la
   * pantalla está desactivada, no hay asistente (no se vuelve al .env a escondidas).
   */
  async function organizacionPropia(req) {
    const org = porOrganizacion ? await deps.organizacionDe(usuarioDe(req)) : null;
    return org !== null && org !== undefined && org !== "" ? String(org) : null;
  }
  async function configInstalacion() {
    // Si hay proveedores cargados desde la pantalla, manda eso (el activo; si no hay activo o es ilegible, no hay
    // asistente: no se vuelve al .env a escondidas). Sin ninguno cargado, la del .env.
    if (await cfgOrg.existe(ORG_INSTALACION).catch(() => false)) {
      const cfg = await cfgOrg.configDe(ORG_INSTALACION);
      return { cfg: cfg ? { ...cfg, organizacion: undefined } : null, fuente: "pantalla" };
    }
    const cfg = leerConfig();
    return { cfg: cfg || null, fuente: cfg ? "entorno" : null };
  }
  async function proveedor(req) {
    const org = await organizacionPropia(req);
    if (org) {
      const cfg = await cfgOrg.configDe(org);
      return cfg ? { ...instanciar(cfg), org } : null;
    }
    const { cfg } = await configInstalacion();
    return cfg && cfg.activo !== false ? { ...instanciar(cfg), org: null } : null;
  }
  const NO_CONFIGURADO = "El asistente no está configurado para tu organización";

  /** null si puede usarlo; si no, el motivo. */
  function vetoUsuario(req, cfg) {
    // Lo decide el perfil (por ejemplo, el módulo "Asistente de IA" de Gjallarhorn), antes que la lista del .env.
    if (deps.puedeUsar && !deps.puedeUsar(usuarioDe(req))) return "Tu perfil no tiene habilitado el asistente";
    if (!cfg.usuarios?.length) return null;
    return cfg.usuarios.includes(usuarioDe(req).username) ? null : "El asistente todavía no está habilitado para tu usuario";
  }

  async function sesionPropia(req, res) {
    const s = await registro.sesion(String(req.params.id || ""));
    if (!s || s.user_id !== String(usuarioDe(req).id)) { res.status(404).json({ error: "Sesión no encontrada" }); return null; }
    return s;
  }

  const esAdmin = deps.esAdmin || ((u) => u.role === "admin");
  // Quién configura la IA de la instalación: el personal administrador (sin organización). Sin organizaciones, el admin.
  // Con organizaciones y sin esStaffAdmin no hay forma de distinguir al personal: nadie la configura desde la pantalla.
  const esStaff = (u) => (typeof deps.esStaffAdmin === "function" ? !!deps.esStaffAdmin(u) : !porOrganizacion && esAdmin(u));

  /**
   * Siempre responde (el ícono se muestra aunque no haya asistente, apagado y con el motivo). `motivo`:
   *   null | "sin_configurar" (la instalación no tiene proveedor) | "organizacion" (su organización no lo tiene)
   *   | "usuario" (no está habilitado para esta persona) | "error" (la configuración no es válida).
   */
  app.get(`${P}/asistente/estado`, auth, async (req, res) => {
    let prov = null, error = null, org = null, errLocal = false;
    try { org = await organizacionPropia(req); prov = await proveedor(req); } catch (e) { error = e.message; errLocal = !!e.soloLocal; }
    const veto = prov ? vetoUsuario(req, prov.cfg) : null;
    const motivo = errLocal ? "no_local" : error ? "error" : !prov ? (org ? "organizacion" : "sin_configurar") : veto ? "usuario" : null;
    res.json({
      nombre: await nombreDe(prov?.cfg || proveedores.configDesdeEntorno()),
      disponible: !!prov && !veto,
      motivo,
      aviso: veto || (errLocal ? error : null),
      puedeConfigurar: !deps.soloLocal && !org && esStaff(usuarioDe(req)),
      origen: prov ? (prov.org ? "organizacion" : "instalacion") : null,
      proveedor: prov?.cfg.proveedor || null,
      modelo: prov?.p.modelo || null,
      datosSalen: prov ? !!prov.p.externo : null,
      herramientas: catalogo.paraUsuario(usuarioDe(req), { puedeEscribir }).length,
      error: error ? (errLocal ? error : "La configuración del asistente no es válida") : null,
    });
  });

  const soloAdmin = (req, res, next) => (esAdmin(usuarioDe(req)) ? next() : res.status(403).json({ error: "Solo administradores" }));

  // Idea tomada del módulo de IA viejo de Gjallarhorn (/api/ai/status y /api/ai/models): ver si el proveedor responde
  // y qué modelos ofrece (en un local, si el modelo elegido está instalado).
  app.get(`${P}/asistente/modelos`, auth, soloAdmin, async (req, res) => {
    let prov;
    try { prov = await proveedor(req); } catch (e) { return res.status(503).json({ error: e.message }); }
    if (!prov) return res.status(503).json({ error: NO_CONFIGURADO });
    try {
      const modelos = await prov.p.modelos();
      res.json({ proveedor: prov.cfg.proveedor, modelo: prov.p.modelo, instalado: modelos.includes(prov.p.modelo), modelos });
    } catch (e) { res.status(502).json({ error: `No se pudo consultar al proveedor: ${e.message}` }); }
  });

  // Pedido mínimo SIN datos de la organización (sin herramientas ni contexto): solo verifica conexión y modelo.
  app.post(`${P}/asistente/probar`, auth, soloAdmin, async (req, res) => {
    let prov;
    try { prov = await proveedor(req); } catch (e) { return res.status(503).json({ error: e.message }); }
    if (!prov) return res.status(503).json({ error: NO_CONFIGURADO });
    const t0 = Date.now();
    try {
      const r = await prov.p.chat({ system: "Respondé solo con la palabra OK.", mensajes: [{ rol: "usuario", contenido: "Prueba de conexión" }], herramientas: [] });
      res.json({ ok: true, proveedor: prov.cfg.proveedor, modelo: prov.p.modelo, datosSalen: !!prov.p.externo, ms: Date.now() - t0, respuesta: String(r.texto || "").slice(0, 100), uso: r.uso });
    } catch (e) { res.status(502).json({ ok: false, error: e.message, ms: Date.now() - t0 }); }
  });

  app.post(`${P}/asistente/sesiones`, auth, async (req, res) => {
    let prov;
    try { prov = await proveedor(req); } catch (e) { return res.status(503).json({ error: e.message }); }
    if (!prov) return res.status(503).json({ error: NO_CONFIGURADO });
    const veto = vetoUsuario(req, prov.cfg);
    if (veto) return res.status(403).json({ error: veto });
    const contexto = limpiarContexto(req.body?.contexto);
    contexto.clientId = (await clienteDelContexto(req, contexto.clientId)) || undefined;
    const id = await registro.crearSesion({ usuario: usuarioDe(req), clientId: contexto.clientId, orgId: prov.org, sistema,
      proveedor: prov.cfg.proveedor, modelo: prov.p.modelo, contexto });
    res.status(201).json({ id });
  });

  app.get(`${P}/asistente/sesiones`, auth, async (req, res) => {
    res.json({ sesiones: await registro.sesionesDe(usuarioDe(req).id, req.query.limite) });
  });

  app.get(`${P}/asistente/sesiones/:id`, auth, async (req, res) => {
    const s = await sesionPropia(req, res);
    if (!s) return;
    const mensajes = (await registro.mensajes(s.id)).map((m) => (m.rol === "usuario"
      ? { rol: "usuario", texto: m.visible ?? m.contenido }
      : m.rol === "asistente" ? { rol: "asistente", texto: m.texto, herramientas: (m.llamadas || []).map((l) => l.nombre) } : null)).filter(Boolean);
    res.json({ sesion: { id: s.id, titulo: s.titulo, estado: s.estado, clientId: s.client_id, creada: s.creada }, mensajes,
      acciones: await registro.acciones(s.id) });
  });

  app.post(`${P}/asistente/sesiones/:id/cortar`, auth, async (req, res) => {
    const s = await sesionPropia(req, res);
    if (!s) return;
    enCurso.get(s.id)?.abort();
    res.json({ ok: true });
  });

  /** Validaciones comunes de un pedido que corre un turno. Devuelve { prov } o responde el error y devuelve null. */
  async function puedeCorrer(req, res, s) {
    if (enCurso.has(s.id)) { res.status(409).json({ error: "El asistente todavía está trabajando en el pedido anterior" }); return null; }
    let prov;
    try { prov = await proveedor(req); } catch (e) { res.status(503).json({ error: e.message }); return null; }
    if (!prov) { res.status(503).json({ error: NO_CONFIGURADO }); return null; }
    // La sesión quedó atada a quien la pagó: si la organización del usuario cambió, no sigue con otra clave.
    if ((s.org_id || null) !== (prov.org || null)) { res.status(409).json({ error: "La configuración del asistente cambió: abrí una conversación nueva" }); return null; }
    const veto = vetoUsuario(req, prov.cfg);
    if (veto) { res.status(403).json({ error: veto }); return null; }
    return prov;
  }

  /**
   * Corre un turno con respuesta en vivo (SSE). `preparar(enviar, credenciales)` puede hacer trabajo antes del
   * turno (ejecutar lo aprobado) y devuelve el mensaje de usuario a agregar.
   */
  async function correrTurno(req, res, s, prov, preparar) {
    let previo = {};
    try { previo = JSON.parse(s.contexto || "{}") || {}; } catch { /* nada */ }
    // Contexto: el que manda la pantalla ahora, o el de la apertura. El clientId siempre revalidado.
    const contexto = req.body?.contexto ? limpiarContexto(req.body.contexto) : previo;
    contexto.clientId = (await clienteDelContexto(req, contexto.clientId)) || undefined;

    const control = new AbortController();
    enCurso.set(s.id, control);
    res.status(200).set({ "Content-Type": "text/event-stream; charset=utf-8", "Cache-Control": "no-cache, no-transform",
      Connection: "keep-alive", "X-Accel-Buffering": "no" });
    res.flushHeaders?.();
    const enviar = (ev) => { if (!res.writableEnded) res.write(`event: ${ev.tipo}\ndata: ${JSON.stringify(ev)}\n\n`); };
    // Si la persona cierra el panel, se corta el trabajo (y el gasto).
    res.on("close", () => { if (!res.writableFinished) control.abort(); });

    const usuario = usuarioDe(req);
    const cred = { autorizacion: req.headers.authorization, clienteContexto: contexto.clientId, sesionId: s.id,
                   ipOrigen: req.ip, idioma: req.headers["x-lang"] };
    try {
      const mensajes = await registro.mensajes(s.id);
      const guardar = await registro.escritorDeMensajes(s.id);
      const nuevo = await preparar({ enviar, cred, contexto, usuario, senal: control.signal });
      mensajes.push(nuevo);
      await guardar(nuevo);

      const r = await ejecutarTurno({
        proveedor: prov.p,
        herramientas: catalogo.paraUsuario(usuario, { puedeEscribir }),
        ejecutor, cred,
        system: armarSystem(sistema, deps.bloqueSistema, await nombreDe(prov.cfg)), mensajes, contexto, senal: control.signal,
        maxPasos: prov.cfg.maxPasos,
        escrituras: deps.escrituras || "proponer",
        alEvento: enviar,
        registrar: { mensaje: guardar, accion: (a) => registro.accion(s.id, a) },
      });
      const espera = r.motivo === "esperando_aprobacion";
      await registro.cerrarTurno(s.id, { uso: r.uso, estado: espera ? "esperando_aprobacion" : "abierta", titulo: String(nuevo.visible || "").slice(0, 120),
        pendientes: espera ? r.propuestas : null });
      enviar({ tipo: "fin", motivo: r.motivo, texto: r.texto, pasos: r.pasos, uso: r.uso, propuestas: r.propuestas });
    } catch (e) {
      console.error(`[${sistema}] asistente:`, e.message);
      enviar({ tipo: "error", error: control.signal.aborted ? "Cortado" : mensajeDeError(e), detalle: e.status ? `proveedor ${e.status}` : undefined });
    } finally {
      enCurso.delete(s.id);
      res.end();
    }
  }

  app.post(`${P}/asistente/sesiones/:id/mensajes`, auth, async (req, res) => {
    const s = await sesionPropia(req, res);
    if (!s) return;
    const texto = typeof req.body?.texto === "string" ? req.body.texto.trim() : "";
    if (!texto) return res.status(400).json({ error: "Falta el pedido" });
    if (texto.length > MAX_TEXTO) return res.status(400).json({ error: `El pedido supera ${MAX_TEXTO} caracteres` });
    const prov = await puedeCorrer(req, res, s);
    if (!prov) return;
    // Un pedido nuevo deja sin efecto lo que quedó esperando aprobación.
    if (s.pendientes) await registro.descartarPendientes(s.id);
    await correrTurno(req, res, s, prov, async ({ contexto }) =>
      ({ rol: "usuario", contenido: `${bloqueContexto({ ...contexto, usuario: quienEs(usuarioDe(req)), permiso: puedeEscribir(usuarioDe(req)) ? undefined : "solo lectura" })}\n\n${texto}`, visible: texto }));
  });

  /**
   * La persona decide sobre los cambios propuestos: { decision: "aprobar" | "rechazar", llamadas?: [ids] }.
   *
   * 🔑 Se ejecuta recién acá, con la sesión de quien aprueba (que es la dueña de la sesión del asistente) y
   * volviendo a pasar por el catálogo filtrado por su rol: si le quitaron permisos entre la propuesta y la
   * aprobación, no se ejecuta. Después el modelo recibe el resultado y lo informa (o sigue con lo que faltaba).
   */
  app.post(`${P}/asistente/sesiones/:id/aprobar`, auth, async (req, res) => {
    const s = await sesionPropia(req, res);
    if (!s) return;
    let pendientes = [];
    try { pendientes = JSON.parse(s.pendientes || "[]") || []; } catch { /* nada */ }
    if (!pendientes.length) return res.status(409).json({ error: "No hay cambios esperando aprobación" });
    const decision = req.body?.decision === "aprobar" ? "aprobar" : "rechazar";
    // Aprobar exige el acceso vigente (pudo cambiar desde que se propuso); rechazar, no: nunca cambia nada.
    if (decision === "aprobar") {
      let prov;
      try { prov = await proveedor(req); } catch (e) { return res.status(503).json({ error: e.message }); }
      const veto = prov ? vetoUsuario(req, prov.cfg) : NO_CONFIGURADO;
      if (veto) return res.status(403).json({ error: veto });
    }
    const elegidas = Array.isArray(req.body?.llamadas) ? new Set(req.body.llamadas.map(String)) : null;
    const prov = await puedeCorrer(req, res, s);
    if (!prov) return;
    await registro.descartarPendientes(s.id);

    await correrTurno(req, res, s, prov, async ({ enviar, cred, usuario, senal }) => {
      const disponibles = new Map(catalogo.paraUsuario(usuario, { puedeEscribir }).map((h) => [h.nombre, h]));
      const lineas = [];
      let cambios = 0;
      for (const p of pendientes) {
        const aprobada = decision === "aprobar" && (!elegidas || elegidas.has(String(p.llamadaId)));
        if (!aprobada) {
          lineas.push(`- RECHAZADA por la persona: ${p.resumen}`);
          await registro.accion(s.id, { herramienta: p.herramienta, entrada: p.entrada, riesgo: p.riesgo, estado: "rechazada", resumen: "rechazada por la persona" });
          continue;
        }
        const h = disponibles.get(p.herramienta);
        if (!h) {
          lineas.push(`- NO SE EJECUTÓ (ya no está disponible para tu rol): ${p.resumen}`);
          await registro.accion(s.id, { herramienta: p.herramienta, entrada: p.entrada, riesgo: p.riesgo, estado: "rechazada", resumen: "sin permiso al aprobar" });
          continue;
        }
        enviar({ tipo: "herramienta", nombre: h.nombre, modulo: h.modulo, escritura: true });
        let r;
        try { r = await ejecutor.ejecutar(h, p.entrada, cred, { senal }); }
        catch (e) { r = { ok: false, estado: 0, contenido: JSON.stringify({ error: "No se pudo ejecutar" }), resumen: e.message }; }
        enviar({ tipo: "resultado", nombre: h.nombre, ok: r.ok, estado: r.estado, escritura: true });
        await registro.accion(s.id, { herramienta: h.nombre, metodo: h.metodo, ruta: h.ruta, entrada: p.entrada, riesgo: h.riesgo,
          estado: r.ok ? "ejecutada" : "fallida", codigo: r.estado, resumen: r.resumen, aprobadaPor: usuario.username });
        if (r.ok) {
          cambios++;
          // Dónde quedó el cambio: el panel ofrece un enlace que lleva la pantalla hasta esa fila.
          if (h.destino) {
            try {
              let salida = null;
              try { salida = JSON.parse(r.contenido); } catch { /* recortado o no JSON */ }
              const d = h.destino(p.entrada, salida);
              if (d && d.tipo && d.id !== undefined && d.id !== null) enviar({ tipo: "hecho", destino: limpiarDestino(d) });
            } catch { /* sin enlace, el cambio igual se hizo */ }
          }
        }
        lineas.push(`- ${r.ok ? "EJECUTADA" : "FALLÓ"}: ${p.resumen} -> ${r.contenido.slice(0, 1500)}`);
      }
      if (cambios) enviar({ tipo: "cambios", cantidad: cambios });
      const visible = decision === "aprobar" ? "Aprobado" : "Rechazado";
      return { rol: "usuario", visible, contenido: `[Decisión de la persona sobre los cambios propuestos: ${visible.toLowerCase()}]\n${lineas.join("\n")}\n\n` +
        "Informá en pocas palabras qué quedó hecho y qué no. Si el pedido original tenía más pasos, seguí con ellos." };
    });
  });

  // Community (solo local) no tiene pantalla de configuración: el proveedor local sale del .env.
  if (!deps.soloLocal) montarInstalacion();
  if (!deps.soloLocal && porOrganizacion && typeof deps.listarOrganizaciones === "function" && typeof deps.esStaffAdmin === "function") montarOrganizaciones();

  /**
   * Configuración de la propia instalación desde la pantalla (Emiliano, 07/12/2026): la usa el personal sin
   * organización. Misma regla que la de las organizaciones: cifrada con la clave maestra, nunca vuelve al navegador,
   * solo proveedores de dirección fija y solo el personal administrador. El .env queda como respaldo.
   */
  function montarInstalacion() {
    const NO = { error: "Solo el personal administrador configura la IA de la instalación" };
    // Personal administrador y SIN organización propia (un admin de una organización nunca toca la de la instalación).
    const soloStaff = async (req, res, next) => {
      try { if (esStaff(usuarioDe(req)) && !(await organizacionPropia(req))) return next(); } catch { /* se niega */ }
      res.status(403).json(NO);
    };
    const auditar = (req, accion, detalle) => Promise.resolve(deps.auditar?.(req, accion, detalle)).catch(() => {});

    app.get(`${P}/asistente/instalacion`, auth, soloStaff, async (req, res) => {
      try {
        const [conf, uso] = await Promise.all([cfgOrg.resumen(), cfgOrg.usoInstalacion()]);
        let entorno = null;
        try {
          const e = leerConfig();
          if (e) entorno = { proveedor: e.proveedor, modelo: e.modelo || null, usuarios: e.usuarios || [], clave: e.clave ? `…${String(e.clave).slice(-4)}` : null };
        } catch (e) { entorno = { error: e.message }; }
        const guardada = conf.get(ORG_INSTALACION) || null;
        res.json({ habilitada: cfgOrg.habilitada(), proveedores: PROVEEDORES_ORG, config: guardada, entorno, uso,
          vigente: guardada ? "pantalla" : entorno && !entorno.error ? "entorno" : null });
      } catch (e) { console.error(`[${sistema}] asistente instalación:`, e.message); res.status(500).json({ error: "No se pudo leer la configuración" }); }
    });

    app.put(`${P}/asistente/instalacion`, auth, soloStaff, async (req, res) => {
      const r = await cfgOrg.guardar(ORG_INSTALACION, req.body, usuarioDe(req).username);
      if (!r.ok) return res.status(r.estado).json({ error: r.error });
      await auditar(req, "ASISTENTE_CONFIG", `IA de la instalación: ${r.proveedor}${r.modelo ? ` ${r.modelo}` : ""}, ${r.activo ? "activa" : "inactiva"}${r.claveNueva ? ", clave nueva" : ""}`);
      res.json({ ok: true });
    });

    // Borra un proveedor (?proveedor=openai) o toda la configuración de la pantalla (sin él: vuelve a la del .env).
    app.delete(`${P}/asistente/instalacion`, auth, soloStaff, async (req, res) => {
      const prov = String(req.query?.proveedor || "").trim().toLowerCase();
      await cfgOrg.borrar(ORG_INSTALACION, prov || undefined);
      await auditar(req, "ASISTENTE_CONFIG", prov
        ? `IA de la instalación: proveedor ${prov} borrado`
        : "IA de la instalación: configuración de la pantalla borrada (vuelve a la del servidor)");
      res.json({ ok: true });
    });

    // Deja activo un solo proveedor (body { proveedor }); proveedor vacío = ninguno (apaga el asistente de la pantalla).
    app.post(`${P}/asistente/instalacion/activar`, auth, soloStaff, async (req, res) => {
      const prov = String(req.body?.proveedor || "").trim().toLowerCase();
      if (prov && !(await cfgOrg.existe(ORG_INSTALACION))) return res.status(404).json({ error: "No hay configuración de la pantalla" });
      if (prov && !(await cfgOrg.configDe(ORG_INSTALACION, { proveedor: prov }))) return res.status(404).json({ error: "Ese proveedor no está cargado" });
      await cfgOrg.soloActivo(ORG_INSTALACION, prov || null);
      await auditar(req, "ASISTENTE_CONFIG", prov ? `IA de la instalación: proveedor activo ${prov}` : "IA de la instalación: sin proveedor activo (apagada)");
      res.json({ ok: true });
    });

    // El proveedor a probar/listar: el pedido (?proveedor=) para uno recién cargado, o el activo por defecto.
    async function provInstalacion(req, res) {
      const pedido = String(req.query?.proveedor || req.body?.proveedor || "").trim().toLowerCase();
      let cfg;
      try { cfg = pedido ? await cfgOrg.configDe(ORG_INSTALACION, { proveedor: pedido }) : (await configInstalacion()).cfg; }
      catch (e) { res.status(400).json({ error: e.message }); return null; }
      if (!cfg) { res.status(404).json({ error: "La instalación no tiene la IA configurada" }); return null; }
      try { return instanciar(cfg); } catch (e) { res.status(400).json({ error: e.message }); return null; }
    }

    app.get(`${P}/asistente/instalacion/modelos`, auth, soloStaff, async (req, res) => {
      const prov = await provInstalacion(req, res);
      if (!prov) return;
      try { const modelos = await prov.p.modelos(); res.json({ modelo: prov.p.modelo, instalado: modelos.includes(prov.p.modelo), modelos }); }
      catch (e) { res.status(502).json({ error: mensajeDeError(e) }); }
    });

    app.post(`${P}/asistente/instalacion/probar`, auth, soloStaff, async (req, res) => {
      const prov = await provInstalacion(req, res);
      if (!prov) return;
      const t0 = Date.now();
      try {
        const r = await prov.p.chat({ system: "Respondé solo con la palabra OK.", mensajes: [{ rol: "usuario", contenido: "Prueba de conexión" }], herramientas: [] });
        res.json({ ok: true, modelo: prov.p.modelo, ms: Date.now() - t0, respuesta: String(r.texto || "").slice(0, 100) });
      } catch (e) { res.status(502).json({ ok: false, error: mensajeDeError(e), ms: Date.now() - t0 }); }
    });

    // Usuarios del personal de la instalación, para elegirlos en vez de escribirlos. Si el sistema no provee la
    // lista, se devuelve vacía y la pantalla cae al campo de texto.
    app.get(`${P}/asistente/instalacion/usuarios`, auth, soloStaff, async (req, res) => {
      try { res.json({ usuarios: deps.listarUsuarios ? await deps.listarUsuarios(null) : [] }); }
      catch (e) { console.error(`[${sistema}] asistente usuarios instalación:`, e.message); res.status(500).json({ error: "No se pudieron leer los usuarios" }); }
    });
  }

  /** Configuración por organización: solo el personal administrador de la instalación (Emiliano, 07/12/2026). */
  function montarOrganizaciones() {
    const soloStaff = (req, res, next) => (deps.esStaffAdmin(usuarioDe(req)) ? next()
      : res.status(403).json({ error: "Solo el personal administrador de la instalación configura la IA de las organizaciones" }));
    const auditar = (req, accion, detalle) => Promise.resolve(deps.auditar?.(req, accion, detalle)).catch(() => {});
    async function organizacion(req, res) {
      const id = String(req.params.org || "");
      const o = (await deps.listarOrganizaciones()).find((x) => String(x.id) === id);
      if (!o) { res.status(404).json({ error: "Organización no encontrada" }); return null; }
      return { id, nombre: o.nombre };
    }

    app.get(`${P}/asistente/organizaciones`, auth, soloStaff, async (req, res) => {
      try {
        const [orgs, conf, uso] = await Promise.all([deps.listarOrganizaciones(), cfgOrg.resumen(), cfgOrg.usoDelMes()]);
        res.json({ habilitada: cfgOrg.habilitada(), proveedores: PROVEEDORES_ORG,
          organizaciones: orgs.map((o) => ({ id: String(o.id), nombre: o.nombre, config: conf.get(String(o.id)) || null,
            uso: uso.get(String(o.id)) || { entrada: 0, salida: 0, sesiones: 0 } })) });
      } catch (e) { console.error(`[${sistema}] asistente organizaciones:`, e.message); res.status(500).json({ error: "No se pudo leer la configuración" }); }
    });

    app.put(`${P}/asistente/organizaciones/:org`, auth, soloStaff, async (req, res) => {
      const o = await organizacion(req, res);
      if (!o) return;
      const r = await cfgOrg.guardar(o.id, req.body, usuarioDe(req).username);
      if (!r.ok) return res.status(r.estado).json({ error: r.error });
      await auditar(req, "ASISTENTE_CONFIG_ORG", `IA de ${o.nombre}: ${r.proveedor}${r.modelo ? ` ${r.modelo}` : ""}, ${r.activo ? "activa" : "inactiva"}${r.claveNueva ? ", clave nueva" : ""}`);
      res.json({ ok: true });
    });

    app.delete(`${P}/asistente/organizaciones/:org`, auth, soloStaff, async (req, res) => {
      const o = await organizacion(req, res);
      if (!o) return;
      const prov = String(req.query?.proveedor || "").trim().toLowerCase();
      await cfgOrg.borrar(o.id, prov || undefined);
      await auditar(req, "ASISTENTE_CONFIG_ORG", prov ? `IA de ${o.nombre}: proveedor ${prov} borrado` : `IA de ${o.nombre}: configuración y claves borradas`);
      res.json({ ok: true });
    });

    // Deja activo un solo proveedor de la organización (body { proveedor }); vacío = ninguno (su asistente se apaga).
    app.post(`${P}/asistente/organizaciones/:org/activar`, auth, soloStaff, async (req, res) => {
      const o = await organizacion(req, res);
      if (!o) return;
      const prov = String(req.body?.proveedor || "").trim().toLowerCase();
      if (prov && !(await cfgOrg.configDe(o.id, { proveedor: prov }))) return res.status(404).json({ error: "Ese proveedor no está cargado para la organización" });
      await cfgOrg.soloActivo(o.id, prov || null);
      await auditar(req, "ASISTENTE_CONFIG_ORG", prov ? `IA de ${o.nombre}: proveedor activo ${prov}` : `IA de ${o.nombre}: sin proveedor activo (apagada)`);
      res.json({ ok: true });
    });

    async function provDeOrg(req, res) {
      const o = await organizacion(req, res);
      if (!o) return null;
      const pedido = String(req.query?.proveedor || req.body?.proveedor || "").trim().toLowerCase();
      const cfg = await cfgOrg.configDe(o.id, pedido ? { proveedor: pedido } : undefined);
      if (!cfg) { res.status(404).json({ error: cfgOrg.habilitada() ? "La organización no tiene la IA configurada" : "Falta ASISTENTE_CLAVE_MAESTRA en el .env" }); return null; }
      try { return { o, prov: instanciar(cfg) }; } catch (e) { res.status(400).json({ error: e.message }); return null; }
    }

    app.get(`${P}/asistente/organizaciones/:org/modelos`, auth, soloStaff, async (req, res) => {
      const x = await provDeOrg(req, res);
      if (!x) return;
      try { const modelos = await x.prov.p.modelos(); res.json({ modelo: x.prov.p.modelo, instalado: modelos.includes(x.prov.p.modelo), modelos }); }
      catch (e) { res.status(502).json({ error: mensajeDeError(e) }); }
    });

    // Pedido mínimo SIN datos (sin herramientas ni contexto): conexión, clave y modelo de la organización.
    app.post(`${P}/asistente/organizaciones/:org/probar`, auth, soloStaff, async (req, res) => {
      const x = await provDeOrg(req, res);
      if (!x) return;
      const t0 = Date.now();
      try {
        const r = await x.prov.p.chat({ system: "Respondé solo con la palabra OK.", mensajes: [{ rol: "usuario", contenido: "Prueba de conexión" }], herramientas: [] });
        await auditar(req, "ASISTENTE_CONFIG_ORG", `IA de ${x.o.nombre}: prueba de conexión correcta`);
        res.json({ ok: true, modelo: x.prov.p.modelo, ms: Date.now() - t0, respuesta: String(r.texto || "").slice(0, 100) });
      } catch (e) { res.status(502).json({ ok: false, error: mensajeDeError(e), ms: Date.now() - t0 }); }
    });

    // Usuarios de la organización, para elegirlos en vez de escribirlos.
    app.get(`${P}/asistente/organizaciones/:org/usuarios`, auth, soloStaff, async (req, res) => {
      const o = await organizacion(req, res);
      if (!o) return;
      try { res.json({ usuarios: deps.listarUsuarios ? await deps.listarUsuarios(o.id) : [] }); }
      catch (e) { console.error(`[${sistema}] asistente usuarios org:`, e.message); res.status(500).json({ error: "No se pudieron leer los usuarios" }); }
    });
  }

  return { catalogo, prepararEsquema: () => prepararEsquema(deps.qRun) };
}

/** Solo campos conocidos y cortos: viajan al navegador. */
function limpiarDestino(d) {
  const t = (v, n) => (v === undefined || v === null ? undefined : String(v).slice(0, n));
  return { tipo: t(d.tipo, 40), id: t(d.id, 80), pestana: t(d.pestana, 40), clientId: t(d.clientId, 80), detalle: t(d.detalle, 120) };
}

module.exports = { mensajeDeError, montar, prepararEsquema, limpiarContexto };
