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

			if let selectedWorkflow = configStore.config.workflows.first(where: { $0.id == selectedID }) {
				WorkflowRuleEditor(
					rule: Binding(
						get: {
							configStore.config.workflows.first(where: { $0.id == selectedWorkflow.id }) ?? selectedWorkflow
						},
						set: { updated in
							guard let index = configStore.config.workflows.firstIndex(where: { $0.id == selectedWorkflow.id }) else {
								return
							}
							configStore.config.workflows[index] = updated
							configStore.save()
						}
					)
				)
				.id(selectedWorkflow.id)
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
				ForEach(rule.steps) { step in
					let stepIndex = rule.steps.firstIndex(where: { $0.id == step.id })
					let stepBinding = Binding(
						get: {
							rule.steps.first(where: { $0.id == step.id }) ?? step
						},
						set: { updated in
							guard let currentIndex = rule.steps.firstIndex(where: { $0.id == step.id }) else {
								return
							}
							rule.steps[currentIndex] = updated
						}
					)

					VStack(alignment: .leading, spacing: 6) {
						HStack {
							Text("Step \((stepIndex ?? 0) + 1)")
								.font(.caption.weight(.semibold))
								.foregroundStyle(.secondary)
							Spacer()
							Button {
								guard let currentIndex = rule.steps.firstIndex(where: { $0.id == step.id }),
									  currentIndex > 0 else { return }
								rule.steps.swapAt(currentIndex, currentIndex - 1)
							} label: {
								Image(systemName: "arrow.up")
							}
							.disabled((stepIndex ?? 0) == 0)

							Button {
								guard let currentIndex = rule.steps.firstIndex(where: { $0.id == step.id }),
									  currentIndex + 1 < rule.steps.count else { return }
								rule.steps.swapAt(currentIndex, currentIndex + 1)
							} label: {
								Image(systemName: "arrow.down")
							}
							.disabled((stepIndex ?? rule.steps.count) + 1 >= rule.steps.count)

							Button(role: .destructive) {
								rule.steps.removeAll { $0.id == step.id }
							} label: {
								Image(systemName: "trash")
							}
						}

						Picker("Kind", selection: stepBinding.kind) {
							ForEach(WorkflowStepKind.allCases) { kind in
								Text(kind.displayName).tag(kind)
							}
						}

						TextField("Value / Command / URL", text: stepBinding.value)
							.font(.body.monospaced())

						if stepBinding.wrappedValue.kind == .shellCommand {
							Toggle("Run in Terminal.app", isOn: stepBinding.runInTerminal)
							TextField("Working Directory (optional)", text: Binding(
								get: { stepBinding.workingDirectory.wrappedValue ?? "" },
								set: { stepBinding.workingDirectory.wrappedValue = $0.isEmpty ? nil : $0 }
							))
							if !stepBinding.runInTerminal.wrappedValue {
								WorkflowTimeoutField(seconds: stepBinding.timeoutSeconds)
							}
						}
						Toggle("Continue after failure", isOn: Binding(
							get: { stepBinding.continueOnError.wrappedValue ?? false },
							set: { stepBinding.continueOnError.wrappedValue = $0 ? true : nil }
						))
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

private struct WorkflowTimeoutField: View {
	@Binding var seconds: Double?
	@State private var input = ""

	var body: some View {
		TextField("Timeout in Seconds (optional)", text: $input)
			.onAppear { input = seconds.map { String($0) } ?? "" }
			.onChange(of: input) { _, value in
				if value.isEmpty {
					seconds = nil
				} else if let timeout = Double(value), timeout.isFinite {
					seconds = timeout
				}
			}
			.onChange(of: seconds) { _, value in
				if Double(input) != value { input = value.map { String($0) } ?? "" }
			}
		if !input.isEmpty && (Double(input).map { $0.isFinite && $0 > 0 } != true) {
			Text("Enter a positive number of seconds.")
				.foregroundStyle(.secondary)
		}
	}
}
