import React from "react";
import { copy } from "../copy.ts";
import { type BackupApi, BackupSettings } from "../interactions/backup-settings.tsx";
import { WelcomeView } from "../interactions/panels-components.tsx";

export { FeedBoot as CloudBoot } from "../atoms/feed-boot.tsx";

export function CloudWelcome({
	user,
	host,
	connectionError,
	callbackFailed,
}: {
	user: boolean;
	host: boolean;
	connectionError: boolean;
	callbackFailed: boolean;
}) {
	if (host && !user && !connectionError)
		return (
			<WelcomeView
				detail={
					<p className="cloud-detail" role="status">
						{copy("web.cloudentry.c4b63bd25d98")}
					</p>
				}
			/>
		);
	if (host && !user)
		return (
			<WelcomeView
				actions={
					<>
						<button type="button" className="solid-button" data-action="refresh">
							{copy("web.cloudentry.b31296c9c33e")}
						</button>
					</>
				}
				detail={<p className="cloud-detail">{copy("web.cloudentry.8b8a45a6a4a2")}</p>}
			/>
		);
	return (
		<WelcomeView
			actions={
				<>
					{!user && (
						<a
							className="solid-button"
							href={callbackFailed ? "/auth/login?login_error=1" : "/auth/login"}
						>
							{copy("auth.loginTitle")}
						</a>
					)}
				</>
			}
			detail={
				user ? (
					<p className="cloud-detail">{copy("web.cloudentry.4da32c150cfa")}</p>
				) : (
					<p className="cloud-detail">{copy("web.onboarding.introduction")}</p>
				)
			}
		/>
	);
}
export function CloudSettings({
	user,
	host,
	backupApi,
	section = "data",
	backupOwner,
	onBackupRestore,
}: {
	user: boolean;
	host: boolean;
	section?: "data" | "backup";
	backupApi?: BackupApi;
	backupOwner?: string;
	onBackupRestore?: () => Promise<void> | void;
}) {
	if (section === "backup")
		return (
			<>
				{user && backupApi && backupOwner && (
					<BackupSettings
						key={backupOwner}
						api={backupApi}
						owner={backupOwner}
						host={host}
						onRestore={onBackupRestore}
					/>
				)}
			</>
		);
	return (
		<>
			<h2>{copy("web.cloudentry.ebdc835e8f87")}</h2>
			<div className="settings-card">
				<div className="setting-row">
					<span>{copy("web.settings.storage.location")}</span>
					<span className="setting-side">{copy("web.settings.storage.cloudAccount")}</span>
				</div>
			</div>
			<div className="settings-card">
				<div className="setting-row">
					<button type="button" className="text-link" data-action="export-all">
						{copy("web.cloud.export")}
					</button>
				</div>
				<div className="setting-row">
					<button type="button" className="text-link warn" data-action="clear-all">
						{copy("web.cloud.clear")}
					</button>
				</div>
			</div>

			{user && host && (
				<div className="settings-card">
					<div className="setting-row">
						<span>{copy("web.cloudentry.4cc5be794516")}</span>
						<button type="button" className="text-link" id="cloud-logout">
							{copy("web.cloudentry.55cce35fb13e")}
						</button>
					</div>
				</div>
			)}
			{user && !host && (
				<div className="settings-card">
					<div className="setting-row">
						<a className="text-link" href="/auth/password/new">
							{copy("auth.changePassword")}
						</a>
					</div>
					<div className="setting-row">
						<a className="text-link" href="/oauth/grants">
							{copy("web.cloudentry.55cce35fb13e")}
						</a>
					</div>
					<div className="setting-row">
						<button type="button" className="text-link" id="cloud-logout">
							{copy("web.cloudentry.3ab8cc15939f")}
						</button>
					</div>
					<div className="setting-row">
						<button type="button" className="text-link warn" id="cloud-logout-all">
							{copy("auth.logoutAll")}
						</button>
					</div>
				</div>
			)}
		</>
	);
}
export function ConfirmActions({
	label,
	action,
	id,
	danger = false,
}: {
	label: string;
	action?: string;
	id?: string;
	danger?: boolean;
}) {
	return (
		<>
			<button type="button" className="soft-button" data-action="close">
				{copy("web.cancel")}
			</button>
			<button
				type="button"
				className="solid-button"
				id={id}
				style={danger ? { background: "var(--alert)" } : undefined}
				data-action={action}
			>
				{label}
			</button>
		</>
	);
}
export function RecoveryNotice({ message, cloud = false }: { message: string; cloud?: boolean }) {
	return (
		<>
			<span role="status">{message}</span>
			{["retry", "export", "discard"].map((action, index) => (
				<button key={action} type="button" className="text-link" data-action={`sync-${action}`}>
					{copy(
						(
							[
								"web.recovery.retrySync",
								"web.recovery.exportPending",
								"web.recovery.useServer",
							] as const
						)[index],
					)}
				</button>
			))}
		</>
	);
}
