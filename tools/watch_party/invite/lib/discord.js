// Public application metadata. Bot credentials never belong in this package.
export const applicationId = '1581540769599193150';
export const verificationKey = '8bfe97ecbffe3b6f1c2d397b05901f604eaccbbeb8bd5489b6bd26b17034ec44';
export const addDiscord = 'https://discord.com/oauth2/authorize?client_id=' + applicationId +
  '&integration_type=1&scope=applications.commands';

const title = {
  type: 3, name: 'anime', description: 'Escribe el título y elige una sugerencia de AniList',
  required: true, autocomplete: true, min_length: 2, max_length: 90,
};
export const command = {
  name: 'eri', type: 1, description: 'Busca anime, abre episodios o entra a una sala de Eri',
  integration_types: [1], contexts: [0, 1, 2],
  options: [
    { type: 1, name: 'anime', description: 'Abre la ficha de un anime en Eri', options: [title] },
    { type: 1, name: 'episodio', description: 'Abre un episodio en tus fuentes de Eri',
      options: [title, { type: 4, name: 'numero', description: 'Número de episodio',
        required: true, min_value: 1, max_value: 99999 }] },
    { type: 1, name: 'sala', description: 'Entra en una sala de Eri sin enviar el código a Discord' },
    { type: 1, name: 'instalar', description: 'Descarga Eri para Android, Windows o Linux' },
    { type: 1, name: 'ayuda', description: 'Aprende a compartir una serie o una sala desde Eri' },
  ],
};
