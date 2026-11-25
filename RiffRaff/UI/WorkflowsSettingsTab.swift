import SwiftUI

/// Settings tab for creating and editing multi-step workflows.
struct WorkflowsSettingsTab: View {
	@Bindable var configStore: ConfigStore
	@State private var selectedID: UUID?

	var body: some View {
		HSplitView {
			VStack(spacing: 0) {
				List(selection: $selectedID) {
					ForEach(configStore.config.workflows) { workflow in
						VStack(alignment: .leading) {
							Text(workflow.name)
								.font(.body.weight(.medium))
							Text("\(workflow.triggerKind.displayName) • \(workflow.steps.count) step(s)")
								.font(.caption)
								.foregroundStyle(.secondary)
						}
						.tag(workflow.id)
					}
				}

				HStack {
					Button {
						let newRule = WorkflowRule(
							name: "New Workflow",
							triggerKind: .directory,
							markerFiles: [],
							steps: [WorkflowStep(kind: .shellCommand, value: "ls -la")]
						)
						configStore.config.workflows.append(newRule)
						configStore.save()
						selectedID = newRule.id
					} label: {
						Image(systemName: "plus")
					}

					Button {
						guard let selectedID else { return }
						configStore.config.workflows.removeAll { $0.id == selectedID }
						self.selectedID = configStore.config.workflows.first?.id
						configStore.save()
					} label: {
						Image(systemName: "minus")
					}
					.disabled(selectedID == nil)

					Spacer()
				}
				.padding(8)
			}
			.frame(minWidth: 190, maxWidth: 230)

			if let index = configStore.config.workflows.firstIndex(where: { $0.id == selectedID }) {
				WorkflowRuleEditor(
					rule: Binding(
						get: { configStore.config.workflows[index] },
						set: { updated in
							configStore.config.workflows[index] = updated
							configStore.save()
						}
					)
				)
				.frame(maxWidth: .infinity, maxHeight: .infinity)
			} else {
				ContentUnavailableView(
					"Select or Add a Workflow",
					systemImage: "flowchart",
					description: Text("Chain shell commands, apps, URLs, and clipboard steps.")
				)
				.frame(maxWidth: .infinity, maxHeight: .infinity)
			}
		}
		.onAppear {
			if selectedID == nil {
				selectedID = configStore.config.workflows.first?.id
			}
		}
	}
}

private struct WorkflowRuleEditor: View {
	@Binding var rule: WorkflowRule

	var body: some View {
		Form {
			Section("Trigger") {
				TextField("Workflow Name", text: $rule.name)

				Picker("Trigger", selection: $rule.triggerKind) {
					ForEach(WorkflowTriggerKind.allCases) { kind in
						Text(kind.displayName).tag(kind)
					}
				}

				if rule.triggerKind == .keyword {
					TextField("Keyword", text: $rule.keyword)
						.font(.body.monospaced())
				} else {
					TextField(
						"Markers / Extensions (comma-separated, empty = all)",
						text: Binding(
							get: { rule.markerFiles.joined(separator: ", ") },
							set: { raw in
								rule.markerFiles = raw
									.split(separator: ",")
									.map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
									.filter { !$0.isEmpty }
							}
						)
					)
					.font(.body.monospaced())
				}
			}

			Section("Steps ({path}, {dir}, {name}, {query}, {prev})") {
				ForEach(Array(rule.steps.enumerated()), id: \.element.id) { index, _ in
					VStack(alignment: .leading, spacing: 6) {
						HStack {
							Text("Step \(index + 1)")
								.font(.caption.weight(.semibold))
								.foregroundStyle(.secondary)
							Spacer()
							Button {
								guard index > 0 else { return }
								rule.steps.swapAt(index, index - 1)
							} label: {
								Image(systemName: "arrow.up")
							}
							.disabled(index == 0)

							Button {
								guard index + 1 < rule.steps.count else { return }
								rule.steps.swapAt(index, index + 1)
							} label: {
								Image(systemName: "arrow.down")
							}
							.disabled(index + 1 >= rule.steps.count)

							Button(role: .destructive) {
								rule.steps.remove(at: index)
							} label: {
								Image(systemName: "trash")
							}
						}

						Picker("Kind", selection: $rule.steps[index].kind) {
							ForEach(WorkflowStepKind.allCases) { kind in
								Text(kind.displayName).tag(kind)
							}
						}

						TextField("Value / Command / URL", text: $rule.steps[index].value)
							.font(.body.monospaced())

						if rule.steps[index].kind == .shellCommand {
							Toggle("Run in Terminal.app", isOn: $rule.steps[index].runInTerminal)
						}
					}
					.padding(.vertical, 4)
				}

				Button("Add Step") {
					rule.steps.append(WorkflowStep(kind: .shellCommand, value: ""))
				}
			}
		}
		.formStyle(.grouped)
	}
}
