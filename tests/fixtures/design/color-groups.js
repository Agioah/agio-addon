// The part of Agio's design prototype that the tests compare with.
  const COLOR_GROUPS = [
    {
      title: "Fondos y superficies",
      items: [
        ["--shell", "Color base de la ventana"],
        ["--win", "Fondo de la ventana (color base o degradado)"],
        ["--side", "Barra lateral, barra inferior y fondos secundarios"],
        ["--panel", "Fondo de tarjetas y paneles"],
        ["--panel2", "Superficie elevada, botones y cabeceras de tabla"],
        ["--field", "Fondo de campos de entrada y selectores"],
        ["--stripe", "Rayado alterno en filas de tabla"],
        ["--hover", "Fondo al pasar el cursor sobre filas o chips"],
      ],
    },
    {
      title: "Bordes y separadores",
      items: [
        ["--line", "Borde estándar de controles, ventanas y menús"],
        ["--rule", "Separador sutil entre filas o secciones"],
        ["--tbline", "Línea divisoria de barra de título y pie"],
        ["--pbd", "Borde específico de tarjetas (.pn)"],
      ],
    },
    {
      title: "Texto y acento",
      items: [
        ["--text", "Texto principal y encabezados"],
        ["--dim", "Texto secundario y etiquetas de apoyo"],
        ["--muted", "Texto atenuado, ayudas y metadatos"],
        ["--acc", "Color de acento de la skin activa"],
        ["--acct", "Tinte translúcido del acento (selección y chips)"],
        ["--on", "Texto sobre fondo de acento sólido (.sg .on, casillas)"],
        ["--btp", "Fondo del botón principal (.bt.p)"],
        ["--btpl", "Borde del botón principal"],
        ["--btpt", "Texto del botón principal"],
        ["--hist", "Línea Histórico del gráfico de precios"],
      ],
    },
    {
      title: "Estados semánticos",
      items: [
        ["--good", "Positivo, ganancia, conectado y éxito"],
        ["--warn", "Aviso, alerta y cambios pendientes"],
        ["--bad", "Negativo, pérdida, error y acciones destructivas"],
        ["--info", "Informativo y distintivos de sincronización"],
      ],
    },
  ];
