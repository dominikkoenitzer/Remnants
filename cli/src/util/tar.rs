/*---------------------------------------------------------------------------------------------
 *  Copyright (c) Microsoft Corporation. All rights reserved.
 *  Licensed under the MIT License. See License.txt in the project root for license information.
 *--------------------------------------------------------------------------------------------*/
use crate::util::errors::{wrap, WrappedError};
use crate::util::extract_safety::{
	ensure_canonical_within_root, prepare_extraction_root, safe_extract_join,
};

use flate2::read::GzDecoder;
use std::fs::{self, File};
use std::io::{Read, Seek};
use std::path::{Path, PathBuf};
use tar::Archive;

use super::errors::wrapdbg;
use super::io::ReportCopyProgress;

fn should_skip_first_segment(file: &fs::File) -> Result<(bool, u64), WrappedError> {
	// unfortunately, we need to re-read the archive here since you cannot reuse
	// `.entries()`. But this will generally only look at one or two files, so this
	// should be acceptably speedy... If not, we could hardcode behavior for
	// different types of archives.

	let tar = GzDecoder::new(file);
	let mut archive = Archive::new(tar);
	let mut entries = archive
		.entries()
		.map_err(|e| wrap(e, "error opening archive"))?;

	let first_name = {
		let file = entries
			.next()
			.expect("expected not to have an empty archive")
			.map_err(|e| wrap(e, "error reading entry file"))?;

		let path = file.path().expect("expected to have path");

		path.iter()
			.next()
			.expect("expected to have non-empty name")
			.to_owned()
	};

	let mut num_entries = 1;
	let mut had_different_prefixes = false;
	for file in entries.flatten() {
		if !had_different_prefixes {
			if let Ok(name) = file.path() {
				if name.iter().next() != Some(&first_name) {
					had_different_prefixes = true;
				}
			}
		}

		num_entries += 1;
	}

	Ok((!had_different_prefixes && num_entries > 1, num_entries)) // prefix removal is invalid if there's only a single file
}

pub fn decompress_tarball<T>(
	mut tar_gz: File,
	parent_path: &Path,
	mut reporter: T,
) -> Result<(), WrappedError>
where
	T: ReportCopyProgress,
{
	let (skip_first, num_entries) = should_skip_first_segment(&tar_gz)?;
	let report_progress_every = num_entries / 20;
	let mut entries_so_far = 0;
	let mut last_reported_at = 0;

	let canonical_root = prepare_extraction_root(parent_path)?;

	// reset since skip logic read the tar already:
	tar_gz
		.rewind()
		.map_err(|e| wrap(e, "error resetting seek position"))?;

	let tar = GzDecoder::new(tar_gz);
	let mut archive = Archive::new(tar);
	archive
		.entries()
		.map_err(|e| wrap(e, "error opening archive"))?
		.filter_map(|e| e.ok())
		.try_for_each::<_, Result<_, WrappedError>>(|mut entry| {
			// approximate progress based on where we are in the archive:
			entries_so_far += 1;
			if entries_so_far - last_reported_at > report_progress_every {
				reporter.report_progress(entries_so_far, num_entries);
				entries_so_far += 1;
				last_reported_at = entries_so_far;
			}

			let entry_path = entry
				.path()
				.map_err(|e| wrap(e, "error reading entry path"))?;

			let relative: PathBuf = if skip_first {
				entry_path.iter().skip(1).collect()
			} else {
				entry_path.into_owned()
			};

			// Skip bare top-level directory entries (e.g. "vscode-server-linux-x64/")
			// once their single segment has been stripped. They contribute no file
			// to extract, and the directory will be created on demand for nested
			// entries below. Only directory entries are skipped; non-directory
			// entries with an empty relative path fall through to
			// `safe_extract_join`, which rejects them.
			if relative.as_os_str().is_empty() && entry.header().entry_type().is_dir() {
				return Ok(());
			}

			let path = safe_extract_join(&canonical_root, &relative)?;

			if let Some(p) = path.parent() {
				fs::create_dir_all(p)
					.map_err(|e| wrap(e, format!("could not create dir for {}", p.display())))?;
				ensure_canonical_within_root(&canonical_root, p)?;
			}

			// A link entry names a second path, which gets the same check as the entry's own.
			let kind = entry.header().entry_type();
			if kind.is_hard_link() || kind.is_symlink() {
				let link = entry
					.link_name()
					.map_err(|e| wrap(e, "error reading entry link name"))?
					.ok_or_else(|| {
						wrap(
							"link entry without a link name",
							format!("refusing extraction entry {}", path.display()),
						)
					})?
					.into_owned();

				if kind.is_hard_link() {
					// Made here, because tar's own unpack resolves the name from the working directory.
					let source_relative: PathBuf = if skip_first {
						link.iter().skip(1).collect()
					} else {
						link
					};
					let source = safe_extract_join(&canonical_root, &source_relative)?;
					ensure_canonical_within_root(&canonical_root, &source)?;
					// A hard link to a symlink copies the symlink, whose target was checked for another folder.
					let source_kind = fs::symlink_metadata(&source).map_err(|e| {
						wrap(
							e,
							format!("could not read link source {}", source.display()),
						)
					})?;
					if source_kind.file_type().is_symlink() {
						return Err(wrap(
							"hard link to a symlink",
							format!(
								"refusing hard link {} -> {}",
								path.display(),
								source.display()
							),
						));
					}
					fs::hard_link(&source, &path).map_err(|e| {
						wrap(
							e,
							format!(
								"could not hard link {} to {}",
								source.display(),
								path.display()
							),
						)
					})?;
					return Ok(());
				}

				#[cfg(unix)]
				{
					use super::extract_safety::validate_symlink_target;
					validate_symlink_target(&canonical_root, &path, &link)?;
				}

				#[cfg(not(unix))]
				{
					return Err(wrap(
						"symlink in an archive for this system",
						format!("refusing symlink {} -> {}", path.display(), link.display()),
					));
				}
			}

			entry
				.unpack(&path)
				.map_err(|e| wrapdbg(e, format!("error unpacking {}", path.display())))?;

			Ok(())
		})?;

	reporter.report_progress(num_entries, num_entries);

	Ok(())
}

pub fn has_gzip_header(path: &Path) -> std::io::Result<(File, bool)> {
	let mut file = fs::File::open(path)?;
	let mut header = [0; 2];
	let _ = file.read_exact(&mut header);

	file.rewind()?;

	Ok((file, header[0] == 0x1f && header[1] == 0x8b))
}

#[cfg(test)]
mod tests {
	use super::*;
	use crate::util::io::SilentCopyProgress;
	use flate2::write::GzEncoder;
	use flate2::Compression;
	use tar::{Builder, Header};

	fn write_dir_entry(builder: &mut Builder<GzEncoder<Vec<u8>>>, name: &str) {
		let mut header = Header::new_gnu();
		header.set_size(0);
		header.set_entry_type(tar::EntryType::Directory);
		header.set_mode(0o755);
		header.set_cksum();
		builder.append_data(&mut header, name, std::io::empty()).unwrap();
	}

	fn write_file_entry(builder: &mut Builder<GzEncoder<Vec<u8>>>, name: &str, contents: &[u8]) {
		let mut header = Header::new_gnu();
		header.set_size(contents.len() as u64);
		header.set_entry_type(tar::EntryType::Regular);
		header.set_mode(0o644);
		header.set_cksum();
		builder.append_data(&mut header, name, contents).unwrap();
	}

	/// Regression test for #317660: a tarball with a bare top-level directory
	/// entry (e.g. `prefix/`) plus files underneath used to fail extraction
	/// with "extraction path resolves outside root" because the bare entry
	/// produced an empty relative path after segment-stripping, whose parent
	/// walked above the extraction root.
	#[test]
	fn decompress_tarball_with_bare_top_level_dir_entry() {
		let tmp = tempfile::tempdir().unwrap();
		let tar_path = tmp.path().join("archive.tar.gz");

		let buf: Vec<u8> = {
			let encoder = GzEncoder::new(Vec::new(), Compression::default());
			let mut builder = Builder::new(encoder);
			write_dir_entry(&mut builder, "prefix/");
			write_file_entry(&mut builder, "prefix/file.txt", b"hello");
			write_file_entry(&mut builder, "prefix/sub/nested.txt", b"world");
			builder.into_inner().unwrap().finish().unwrap()
		};

		fs::write(&tar_path, &buf).unwrap();

		let out_dir = tmp.path().join("out");
		fs::create_dir_all(&out_dir).unwrap();

		let file = fs::File::open(&tar_path).unwrap();
		decompress_tarball(file, &out_dir, SilentCopyProgress()).expect("extraction should succeed");

		assert_eq!(fs::read(out_dir.join("file.txt")).unwrap(), b"hello");
		assert_eq!(fs::read(out_dir.join("sub/nested.txt")).unwrap(), b"world");
	}

	fn write_link_entry(
		builder: &mut Builder<GzEncoder<Vec<u8>>>,
		name: &str,
		target: &str,
		kind: tar::EntryType,
	) {
		let mut header = Header::new_gnu();
		header.set_size(0);
		header.set_entry_type(kind);
		header.set_mode(0o777);
		builder.append_link(&mut header, name, target).unwrap();
	}

	fn tarball(entries: impl FnOnce(&mut Builder<GzEncoder<Vec<u8>>>)) -> Vec<u8> {
		let encoder = GzEncoder::new(Vec::new(), Compression::default());
		let mut builder = Builder::new(encoder);
		entries(&mut builder);
		builder.into_inner().unwrap().finish().unwrap()
	}

	#[test]
	fn a_hard_link_out_of_the_root_is_refused() {
		let tmp = tempfile::tempdir().unwrap();
		let outside = tmp.path().join("outside.txt");
		fs::write(&outside, b"none of the archive's business").unwrap();

		let buf = tarball(|builder| {
			write_file_entry(builder, "prefix/file.txt", b"hello");
			write_link_entry(
				builder,
				"prefix/hard",
				outside.to_str().unwrap(),
				tar::EntryType::Link,
			);
		});
		let tar_path = tmp.path().join("archive.tar.gz");
		fs::write(&tar_path, &buf).unwrap();

		let out_dir = tmp.path().join("out");
		let file = fs::File::open(&tar_path).unwrap();
		let result = decompress_tarball(file, &out_dir, SilentCopyProgress());

		assert!(result.is_err(), "extraction should refuse the hard link");
		assert!(
			!out_dir.join("hard").exists(),
			"no link should be left behind"
		);
		assert_eq!(
			fs::read(&outside).unwrap(),
			b"none of the archive's business"
		);
	}

	/// The link goes to the extracted copy, not to that name in the working directory.
	#[test]
	fn a_hard_link_inside_the_archive_still_works() {
		let tmp = tempfile::tempdir().unwrap();
		let buf = tarball(|builder| {
			write_file_entry(builder, "prefix/file.txt", b"hello");
			write_link_entry(
				builder,
				"prefix/same",
				"prefix/file.txt",
				tar::EntryType::Link,
			);
		});
		let tar_path = tmp.path().join("archive.tar.gz");
		fs::write(&tar_path, &buf).unwrap();

		let out_dir = tmp.path().join("out");
		let file = fs::File::open(&tar_path).unwrap();
		decompress_tarball(file, &out_dir, SilentCopyProgress())
			.expect("extraction should succeed");

		assert_eq!(fs::read(out_dir.join("same")).unwrap(), b"hello");
	}

	#[cfg(unix)]
	#[test]
	fn a_symlink_out_of_the_root_is_refused() {
		let tmp = tempfile::tempdir().unwrap();
		let buf = tarball(|builder| {
			write_file_entry(builder, "prefix/file.txt", b"hello");
			write_link_entry(builder, "prefix/away", "/etc", tar::EntryType::Symlink);
		});
		let tar_path = tmp.path().join("archive.tar.gz");
		fs::write(&tar_path, &buf).unwrap();

		let out_dir = tmp.path().join("out");
		let file = fs::File::open(&tar_path).unwrap();
		let result = decompress_tarball(file, &out_dir, SilentCopyProgress());

		assert!(result.is_err(), "extraction should refuse the symlink");
		assert!(
			fs::symlink_metadata(out_dir.join("away")).is_err(),
			"no link should be left behind"
		);
	}

	#[cfg(unix)]
	#[test]
	fn a_symlink_back_to_its_own_folder_is_kept() {
		let tmp = tempfile::tempdir().unwrap();
		let buf = tarball(|builder| {
			write_file_entry(builder, "prefix/file.txt", b"hello");
			write_link_entry(builder, "prefix/here", ".", tar::EntryType::Symlink);
		});
		let tar_path = tmp.path().join("archive.tar.gz");
		fs::write(&tar_path, &buf).unwrap();

		let out_dir = tmp.path().join("out");
		let file = fs::File::open(&tar_path).unwrap();
		decompress_tarball(file, &out_dir, SilentCopyProgress())
			.expect("extraction should succeed");

		assert_eq!(fs::read_link(out_dir.join("here")).unwrap(), Path::new("."));
		assert_eq!(fs::read(out_dir.join("here/file.txt")).unwrap(), b"hello");
	}

	#[cfg(unix)]
	fn unpack(entries: impl FnOnce(&mut Builder<GzEncoder<Vec<u8>>>)) -> (tempfile::TempDir, bool) {
		let tmp = tempfile::tempdir().unwrap();
		fs::write(tmp.path().join("victim"), b"outside").unwrap();
		let tar_path = tmp.path().join("archive.tar.gz");
		fs::write(&tar_path, tarball(entries)).unwrap();
		let file = fs::File::open(&tar_path).unwrap();
		let done = decompress_tarball(file, &tmp.path().join("out"), SilentCopyProgress()).is_ok();
		(tmp, done)
	}

	/// `up` is the root itself, so `f` reads as inside and is the file beside the root.
	#[cfg(unix)]
	#[test]
	fn a_chain_of_symlinks_out_of_the_root_is_refused() {
		let (tmp, done) = unpack(|builder| {
			let link = tar::EntryType::Symlink;
			write_link_entry(builder, "prefix/x/y/z/up", "../../..", link);
			write_link_entry(builder, "prefix/f", "x/y/z/up/../victim", link);
			write_file_entry(builder, "prefix/./f", b"from the archive");
		});
		assert!(!done, "extraction should refuse the chain");
		assert!(fs::symlink_metadata(tmp.path().join("out/f")).is_err());
		assert_eq!(fs::read(tmp.path().join("victim")).unwrap(), b"outside");
	}

	#[cfg(unix)]
	#[test]
	fn a_chain_of_symlinks_makes_no_folder_outside() {
		let (tmp, done) = unpack(|builder| {
			let link = tar::EntryType::Symlink;
			write_link_entry(builder, "prefix/x/y/z/up", "../../..", link);
			write_link_entry(builder, "prefix/f", "x/y/z/up/..", link);
			write_file_entry(builder, "prefix/f/made/file.txt", b"from the archive");
		});
		assert!(!done, "extraction should refuse the chain");
		assert!(!tmp.path().join("made").exists());
	}

	#[cfg(unix)]
	#[test]
	fn a_symlink_placed_through_a_symlink_is_refused() {
		let (tmp, done) = unpack(|builder| {
			let link = tar::EntryType::Symlink;
			write_link_entry(builder, "prefix/x/y/z/up", "../../..", link);
			write_link_entry(builder, "prefix/x/y/z/up/f", "../victim", link);
		});
		assert!(!done, "extraction should refuse the link");
		assert!(fs::symlink_metadata(tmp.path().join("out/f")).is_err());
	}

	#[cfg(unix)]
	#[test]
	fn a_hard_link_to_a_symlink_is_refused() {
		let (tmp, done) = unpack(|builder| {
			let link = tar::EntryType::Symlink;
			write_link_entry(builder, "prefix/x/y/z/up", "../../..", link);
			write_link_entry(builder, "prefix/h", "prefix/x/y/z/up", tar::EntryType::Link);
		});
		assert!(!done, "extraction should refuse the hard link");
		assert!(fs::symlink_metadata(tmp.path().join("out/h")).is_err());
	}

	#[cfg(unix)]
	#[test]
	fn the_symlinks_of_ordinary_archives_are_kept() {
		let (tmp, done) = unpack(|builder| {
			let link = tar::EntryType::Symlink;
			write_file_entry(builder, "prefix/Versions/A/bin/tool", b"tool");
			write_link_entry(builder, "prefix/Versions/Current", "A", link);
			write_link_entry(builder, "prefix/tool", "Versions/Current/bin/tool", link);
			write_link_entry(
				builder,
				"prefix/m/.bin/tool",
				"../../Versions/A/bin/tool",
				link,
			);
		});
		assert!(done, "extraction should succeed");
		for name in ["tool", "m/.bin/tool"] {
			assert_eq!(
				fs::read(tmp.path().join("out").join(name)).unwrap(),
				b"tool"
			);
		}
	}

	#[cfg(windows)]
	#[test]
	fn a_symlink_is_refused_on_windows() {
		let tmp = tempfile::tempdir().unwrap();
		let buf = tarball(|builder| {
			write_file_entry(builder, "prefix/file.txt", b"hello");
			write_link_entry(builder, "prefix/same", "file.txt", tar::EntryType::Symlink);
		});
		let tar_path = tmp.path().join("archive.tar.gz");
		fs::write(&tar_path, &buf).unwrap();

		let out_dir = tmp.path().join("out");
		let file = fs::File::open(&tar_path).unwrap();
		let error = decompress_tarball(file, &out_dir, SilentCopyProgress()).unwrap_err();
		assert!(error.to_string().contains("refusing symlink"), "{error}");
	}

	#[test]
	fn unusual_names_come_out_as_they_went_in() {
		let long = "l".repeat(200);
		let names = vec![
			"a name with spaces.txt".to_string(),
			"Müller.txt".to_string(),
			"Mu\u{308}ller-combining.txt".to_string(),
			"🌸.txt".to_string(),
			"case.txt".to_string(),
			"CASE.txt".to_string(),
			format!("{long}.txt"),
		];

		let tmp = tempfile::tempdir().unwrap();
		let buf = tarball(|builder| {
			write_file_entry(builder, "prefix/anchor.txt", b"anchor");
			for name in &names {
				write_file_entry(builder, &format!("prefix/{name}"), name.as_bytes());
			}
		});
		let tar_path = tmp.path().join("archive.tar.gz");
		fs::write(&tar_path, &buf).unwrap();

		let out_dir = tmp.path().join("out");
		let file = fs::File::open(&tar_path).unwrap();
		decompress_tarball(file, &out_dir, SilentCopyProgress())
			.expect("extraction should succeed");

		for name in &names {
			let written = fs::read(out_dir.join(name))
				.unwrap_or_else(|e| panic!("{name} should be there: {e}"));
			// On a case folding volume the two case names are one file, and the later entry wins.
			if !name.eq_ignore_ascii_case("case.txt") {
				assert_eq!(written, name.as_bytes(), "{name} should hold its own line");
			}
		}
	}
}
