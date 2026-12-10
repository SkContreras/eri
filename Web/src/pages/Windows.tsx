import InstallationPage from '../components/InstallationPage';

const installCommand = 'irm https://raw.githubusercontent.com/jephersonRD/JiruHub/main/jiru-install/install.ps1 | iex';

export default function Windows() {
  return (
    <InstallationPage
      installCommand={installCommand}
      platform="Windows"
      instruction="Pega esto en tu PowerShell"
      icon={(
        <svg fill="currentColor" strokeWidth="0" viewBox="0 0 448 512" className="w-5 h-5 text-[rgba(30,50,90,0.8)]">
                  <path d="M0 93.7l183.6-25.3v177.4H0V93.7zm0 324.6l183.6 25.3V268.4H0v149.9zm203.8 28L448 480V268.4H203.8v177.9zm0-380.6v180.1H448V32L203.8 65.7z" />
                </svg>
      )}
    />
  );
}
